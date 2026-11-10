#!/usr/bin/env bash
# Deploys the AKS Store Demo to Azure Container Apps with Service Bus and Cosmos DB for NoSQL.
# Apps use system-assigned managed identity. Safe to rerun.
set -euo pipefail

RG=${RG:-aca-store}
LOCATION=${LOCATION:-westeurope}
TAG=${TAG:-2.2.0}
IMAGES=ghcr.io/azure-samples/aks-store-demo

SUB=$(az account show --query id -o tsv)
SUFFIX=$(printf '%s' "$SUB/$RG" | sha1sum | cut -c1-6)
ENV=cae-store-$SUFFIX
SB=sb-store-$SUFFIX
COSMOS=cosmos-store-$SUFFIX
QUEUE=orders
DB=orderdb
CONTAINER=orders

log() { echo "== $*"; }

log "Resource group $RG"
az group create -n "$RG" -l "$LOCATION" -o none

log "Service Bus $SB"
az servicebus namespace create -g "$RG" -n "$SB" -l "$LOCATION" --sku Standard --disable-local-auth true -o none
az servicebus queue create -g "$RG" --namespace-name "$SB" -n "$QUEUE" -o none
SB_HOST="$SB.servicebus.windows.net"
QUEUE_ID=$(az servicebus queue show -g "$RG" --namespace-name "$SB" -n "$QUEUE" --query id -o tsv)

log "Cosmos DB $COSMOS"
if ! az cosmosdb show -g "$RG" -n "$COSMOS" -o none 2>/dev/null; then
  az cosmosdb create -g "$RG" -n "$COSMOS" --kind GlobalDocumentDB \
    --locations regionName="$LOCATION" --capabilities EnableServerless -o none
fi
az cosmosdb sql database create -g "$RG" -a "$COSMOS" -n "$DB" -o none
az cosmosdb sql container create -g "$RG" -a "$COSMOS" -d "$DB" -n "$CONTAINER" -p /storeId -o none
COSMOS_ENDPOINT=$(az cosmosdb show -g "$RG" -n "$COSMOS" --query documentEndpoint -o tsv)

log "Container Apps environment $ENV"
if ! az containerapp env show -g "$RG" -n "$ENV" -o none 2>/dev/null; then
  az containerapp env create -g "$RG" -n "$ENV" -l "$LOCATION" --enable-workload-profiles -o none
fi
ENV_ID=$(az containerapp env show -g "$RG" -n "$ENV" --query id -o tsv)

# Applies a container app spec (YAML on stdin) with an idempotent ARM PUT, then waits for provisioning.
APP_API=2024-03-01
apply_app() {
  local name=$1 body url state
  body=$(python3 -c 'import sys, json, yaml; d = yaml.safe_load(sys.stdin); p = d["properties"]; p["environmentId"] = p.pop("managedEnvironmentId"); print(json.dumps(d))')
  url="https://management.azure.com/subscriptions/$SUB/resourceGroups/$RG/providers/Microsoft.App/containerApps/$name?api-version=$APP_API"
  az rest --method put --url "$url" --body "$body" -o none
  for _ in $(seq 60); do
    state=$(az rest --method get --url "$url" --query properties.provisioningState -o tsv)
    [ "$state" = Succeeded ] && break
    [ "$state" = Failed ] && { echo "App $name failed to provision" >&2; exit 1; }
    sleep 10
  done
  log "App $name $state"
}

# Internal ingress that keeps the Kubernetes contract: callers use http://<app>:<port>.
# The main target port can't be repeated in additionalPortMappings, so it points at an unused port.
backend_ingress() {
  cat <<EOF
    ingress:
      external: false
      targetPort: 8000
      transport: http
      allowInsecure: true
      additionalPortMappings:
        - external: false
          targetPort: $1
          exposedPort: $1
EOF
}

apply_app order-service <<EOF
location: $LOCATION
identity:
  type: SystemAssigned
properties:
  managedEnvironmentId: $ENV_ID
  configuration:
$(backend_ingress 3000)
  template:
    scale: { minReplicas: 1, maxReplicas: 1 }
    containers:
      - name: order-service
        image: $IMAGES/order-service:$TAG
        resources: { cpu: 0.25, memory: 0.5Gi }
        env:
          - { name: ORDER_QUEUE_HOSTNAME, value: "$SB_HOST" }
          - { name: ORDER_QUEUE_NAME, value: "$QUEUE" }
          - { name: FASTIFY_ADDRESS, value: "0.0.0.0" }
        probes:
          - { type: Startup, httpGet: { path: /health, port: 3000 }, initialDelaySeconds: 20, periodSeconds: 10, failureThreshold: 5 }
          - { type: Readiness, httpGet: { path: /health, port: 3000 }, initialDelaySeconds: 3, periodSeconds: 5, failureThreshold: 3 }
          - { type: Liveness, httpGet: { path: /health, port: 3000 }, initialDelaySeconds: 3, periodSeconds: 3, failureThreshold: 5 }
EOF

apply_app makeline-service <<EOF
location: $LOCATION
identity:
  type: SystemAssigned
properties:
  managedEnvironmentId: $ENV_ID
  configuration:
$(backend_ingress 3001)
  template:
    scale: { minReplicas: 1, maxReplicas: 1 }
    containers:
      - name: makeline-service
        image: $IMAGES/makeline-service:$TAG
        resources: { cpu: 0.25, memory: 0.5Gi }
        env:
          - { name: USE_WORKLOAD_IDENTITY_AUTH, value: "true" }
          - { name: ORDER_QUEUE_HOSTNAME, value: "$SB_HOST" }
          - { name: ORDER_QUEUE_NAME, value: "$QUEUE" }
          - { name: ORDER_DB_API, value: cosmosdbsql }
          - { name: ORDER_DB_URI, value: "$COSMOS_ENDPOINT" }
          - { name: ORDER_DB_NAME, value: "$DB" }
          - { name: ORDER_DB_CONTAINER_NAME, value: "$CONTAINER" }
          - { name: ORDER_DB_PARTITION_KEY, value: storeId }
          - { name: ORDER_DB_PARTITION_VALUE, value: pets }
        probes:
          - { type: Startup, httpGet: { path: /liveness, port: 3001 }, periodSeconds: 5, failureThreshold: 10 }
          - { type: Readiness, httpGet: { path: /health, port: 3001 }, initialDelaySeconds: 3, periodSeconds: 5, failureThreshold: 3 }
          - { type: Liveness, httpGet: { path: /liveness, port: 3001 }, initialDelaySeconds: 3, periodSeconds: 3, failureThreshold: 5 }
EOF

apply_app product-service <<EOF
location: $LOCATION
properties:
  managedEnvironmentId: $ENV_ID
  configuration:
$(backend_ingress 3002)
  template:
    scale: { minReplicas: 1, maxReplicas: 1 }
    containers:
      - name: product-service
        image: $IMAGES/product-service:$TAG
        resources: { cpu: 0.25, memory: 0.5Gi }
        probes:
          - { type: Readiness, httpGet: { path: /health, port: 3002 }, initialDelaySeconds: 3, periodSeconds: 5, failureThreshold: 3 }
          - { type: Liveness, httpGet: { path: /health, port: 3002 }, initialDelaySeconds: 3, periodSeconds: 3, failureThreshold: 5 }
EOF

for fe in store-front:8080 store-admin:8081; do
  name=${fe%%:*}; port=${fe##*:}
  apply_app "$name" <<EOF
location: $LOCATION
properties:
  managedEnvironmentId: $ENV_ID
  configuration:
    ingress:
      external: true
      targetPort: $port
      transport: http
  template:
    scale: { minReplicas: 1, maxReplicas: 1 }
    containers:
      - name: $name
        image: $IMAGES/$name:$TAG
        resources: { cpu: 0.25, memory: 0.5Gi }
        probes:
          - { type: Startup, httpGet: { path: /health, port: $port }, initialDelaySeconds: 5, periodSeconds: 5, failureThreshold: 3 }
          - { type: Readiness, httpGet: { path: /health, port: $port }, initialDelaySeconds: 3, periodSeconds: 3, failureThreshold: 3 }
          - { type: Liveness, httpGet: { path: /health, port: $port }, initialDelaySeconds: 3, periodSeconds: 3, failureThreshold: 5 }
EOF
done

apply_app virtual-customer <<EOF
location: $LOCATION
properties:
  managedEnvironmentId: $ENV_ID
  template:
    scale: { minReplicas: 1, maxReplicas: 1 }
    containers:
      - name: virtual-customer
        image: $IMAGES/virtual-customer:$TAG
        resources: { cpu: 0.25, memory: 0.5Gi }
        env:
          - { name: ORDER_SERVICE_URL, value: "http://order-service:3000/" }
          - { name: ORDERS_PER_HOUR, value: "100" }
EOF

apply_app virtual-worker <<EOF
location: $LOCATION
properties:
  managedEnvironmentId: $ENV_ID
  template:
    scale: { minReplicas: 1, maxReplicas: 1 }
    containers:
      - name: virtual-worker
        image: $IMAGES/virtual-worker:$TAG
        resources: { cpu: 0.25, memory: 0.5Gi }
        env:
          - { name: MAKELINE_SERVICE_URL, value: "http://makeline-service:3001" }
          - { name: ORDERS_PER_HOUR, value: "100" }
EOF

log "Role assignments"
principal() { az containerapp show -g "$RG" -n "$1" --query identity.principalId -o tsv; }
ORDER_PID=$(principal order-service)
MAKELINE_PID=$(principal makeline-service)

assign() {
  az role assignment create --assignee-object-id "$1" --assignee-principal-type ServicePrincipal \
    --role "$2" --scope "$3" -o none
}
assign "$ORDER_PID" "Azure Service Bus Data Sender" "$QUEUE_ID"
assign "$MAKELINE_PID" "Azure Service Bus Data Receiver" "$QUEUE_ID"

COSMOS_ROLE=$(az cosmosdb sql role definition list -g "$RG" -a "$COSMOS" \
  --query "[?roleName=='Cosmos DB Built-in Data Contributor'].id" -o tsv)
if [ -z "$(az cosmosdb sql role assignment list -g "$RG" -a "$COSMOS" \
  --query "[?principalId=='$MAKELINE_PID' && roleDefinitionId=='$COSMOS_ROLE'].id" -o tsv)" ]; then
  az cosmosdb sql role assignment create -g "$RG" -a "$COSMOS" --scope / \
    --principal-id "$MAKELINE_PID" --role-definition-id "$COSMOS_ROLE" -o none
fi

log "Endpoints"
for app in store-front store-admin; do
  echo "$app: https://$(az containerapp show -g "$RG" -n "$app" --query properties.configuration.ingress.fqdn -o tsv)"
done
