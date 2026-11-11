# Running the AKS Store Demo on Azure Container Apps

## Goal

Test the claim that the average developer shouldn't have to deal with networking and storage details at the AKS level. The workload is the AKS Store Demo: aca-store.yaml for AKS, deploy.sh for Container Apps. The focus is the developer workflow: run locally, then integrate in a central dev/test environment.

Conclusion: the claim holds for this workload, with one exception. On Container Apps the developer deals with apps, ingress and identity, and never with nodes, pods, DNS or load balancers. The exception is service ports: the front end images call backends on `service:port`, which needs an extra port mapping per backend. Updating the images to call `http://<service>` removes it.

## Developer view: AKS vs Container Apps

The two deployments differ in two ways at once: the platform, and the backends (self-hosted RabbitMQ and DocumentDB on AKS, Service Bus and Cosmos DB on Container Apps). The demo's own AKS path with managed backends is noted where it differs.

| Concern | AKS (aca-store.yaml) | Container Apps (deploy.sh) |
|---|---|---|
| What the developer writes | 19 Kubernetes objects in 602 lines: 7 Deployments, 2 StatefulSets, 7 Services, 2 Secrets, 1 ConfigMap | 7 app specs plus az commands for the backends, 226 lines |
| Platform visible to the developer | 3 nodes, 27 node agents, 19 system pods next to 9 store pods | One environment |
| Queue and database | RabbitMQ and DocumentDB run as pods, with username and password in Secrets and env vars | Service Bus and Cosmos DB, no credentials |
| Identity | Not used. The demo's AKS path with managed backends uses one user-assigned identity with workload identity, set through Helm values | One line per app: `identity: type: SystemAssigned`, plus role assignments |
| Calling another service | ClusterIP Service per backend, `http://<service>:<port>` | Built-in DNS, `http://<app>`. Keeping `:<port>` needs an extra port mapping |
| Public endpoint | LoadBalancer Service per front end | External ingress, HTTPS FQDN with TLS terminated by the platform |
| Health probes | HTTP, TCP and exec | HTTP and TCP only |
| Sizing | Requests from 1m CPU and 1Mi memory | Fixed combinations, smallest 0.25 cores and 0.5Gi |
| Startup ordering | Init container waits for RabbitMQ | Not needed: managed backends are up before the apps |
| Storage | No volumes | No volumes |

## Current state on AKS

Workload (aca-store.yaml):

- Backends: DocumentDB (MongoDB-compatible) and RabbitMQ, each a single-replica StatefulSet without volume claims.
- Services: order-service, makeline-service, product-service.
- Front ends: store-front and store-admin, each behind a LoadBalancer Service.
- Load generators: virtual-customer and virtual-worker.

Cluster footprint (aks-inspector, Node view, images/aks-inspector-nodes.png):

- 3 nodes, 56 pods: 10 user, 19 system, 27 node agents.
- The store is 9 pods in the pets namespace, requesting 22m CPU and 662Mi memory in total.
- Each node runs 9 node agents (0.55 cores, 1.3 GiB per node). One of the three nodes runs no user pods.

## Target on Container Apps

### Resources

- A Container Apps environment of the workload profiles type, without a virtual network, plus a Log Analytics workspace.
- A Service Bus namespace with an `orders` queue and local auth disabled.
- A serverless Cosmos DB for NoSQL account with database `orderdb` and container `orders`, partition key `/storeId`.

### Apps

| App | Ingress | Identity | Calls |
|---|---|---|---|
| store-front | external HTTP, target 8080 | none | order-service:3000, product-service:3002 |
| store-admin | external HTTP, target 8081 | none | makeline-service:3001, order-service:3000, product-service:3002 |
| order-service | internal, port 3000 | system-assigned | Service Bus |
| makeline-service | internal, port 3001 | system-assigned | Service Bus, Cosmos DB |
| product-service | internal, port 3002 | none | |
| virtual-customer | none | none | order-service:3000 |
| virtual-worker | none | none | makeline-service:3001 |

Each app runs one replica at 0.25 cores and 0.5Gi: 1.75 cores and 3.5Gi in total.

### Backend ports

The backends keep their Kubernetes ports through an internal additional port mapping (target and exposed port 3000, 3001 or 3002). The additional mapping can't repeat the main target port, so the main ingress target port is set to 8000, where nothing listens.

### Role assignments

- order-service: Azure Service Bus Data Sender, scoped to the queue.
- makeline-service: Azure Service Bus Data Receiver, scoped to the queue, and Cosmos DB Built-in Data Contributor on the account.

## AKS to Container Apps mapping

| AKS | Container Apps |
|---|---|
| Nodes, node pool, node agents | Container Apps environment |
| LoadBalancer Services | External ingress on store-front and store-admin |
| ClusterIP Services and CoreDNS | Internal ingress with additional port mappings, built-in DNS |
| DocumentDB and RabbitMQ StatefulSets | Cosmos DB and Service Bus |
| 7 store Deployments | 7 container apps |

## Workload changes

- Remove the DocumentDB and RabbitMQ StatefulSets, Services and Secrets, and the init container that waits for RabbitMQ.
- order-service: set `ORDER_QUEUE_HOSTNAME` to `<namespace>.servicebus.windows.net` and `ORDER_QUEUE_NAME=orders`. Without username and password the code uses `DefaultAzureCredential`.
- makeline-service: set `USE_WORKLOAD_IDENTITY_AUTH=true`, `ORDER_QUEUE_HOSTNAME`, `ORDER_QUEUE_NAME`, `ORDER_DB_API=cosmosdbsql`, `ORDER_DB_URI` (Cosmos endpoint), `ORDER_DB_NAME`, `ORDER_DB_CONTAINER_NAME`, `ORDER_DB_PARTITION_KEY=storeId`, `ORDER_DB_PARTITION_VALUE=pets`.
- Service URLs stay as in aca-store.yaml (`http://order-service:3000/`, `http://makeline-service:3001`).
- Drop the exec probes on virtual-customer and virtual-worker.
- Images are unchanged (2.2.0).

## Deploying

deploy.sh creates everything in one resource group and is safe to rerun. Order: Service Bus, Cosmos DB, environment, apps, role assignments.

- Environment creation took about 20 minutes on the first run.
- Apps are applied with an ARM PUT rather than `az containerapp create --yaml`, which returned HTTP 400 for store-front.
- On first start, both services were refused by Service Bus until their roles took effect: makeline-service for about 2 minutes, order-service for about 4 minutes, returning HTTP 500 to virtual-customer meanwhile. Both recovered without a restart.
- Verified end to end: store-front lists products and places orders, store-admin shows the order queue, virtual-customer and virtual-worker create and process orders through Service Bus and Cosmos DB.

## Developer workflow

### Local

- docker-compose.yml in the aks-store-demo repo builds all services from source and runs DocumentDB and RabbitMQ. This is the fast inner loop and works the same for both platforms.
- To test the Azure code path, run the services locally against a shared dev Service Bus and Cosmos DB. `DefaultAzureCredential` picks up the developer's `az login`. Each developer needs the same data roles as the apps.
- The Service Bus emulator authenticates with a static connection string, and the Cosmos DB vNext emulator doesn't enforce authentication. Neither exercises the identity path.

### Central dev/test on Container Apps

- One shared environment, created once. At about 20 minutes per environment, per-branch environments are slow; per-branch apps or revisions in the shared environment fit better.
- This is the first place where Service Bus, Cosmos DB and system-assigned identity run together.
- Expect a few minutes of authorization errors after a new app's roles are assigned. Role changes on an app that already cached its authorization data can take up to about 24 hours.

## Reuse from aks-store-demo

- `infra/bicep/servicebus.bicep` and `infra/bicep/cosmosdb.bicep` create the backends. Changes needed: roles to each app's system-assigned principal instead of one user-assigned identity, Data Sender and Data Receiver instead of Data Owner, Cosmos DB Built-in Data Contributor instead of the custom role.
- `azure.yaml` deploys to AKS through Helm only. A Container Apps path needs its own azd service definition, or deploy.sh.

## Open items

- ai-service: product-service points to it, but aca-store.yaml doesn't define it. The store runs without it.
- Front end images that call `http://<service>` without a port, to remove the additional port mappings.
- Why `az containerapp create --yaml` returns HTTP 400 for store-front.

## Sources

- aca-store.yaml and deploy.sh (this folder).
- runs/verification.md and runs/deploy-run*.log (this folder).
- images/aks-inspector-nodes.png: aks-inspector, Node view.
- aks-store-demo repository, tag 2.2.0 and main:
  - order-service README and `plugins/messagequeue.js`
  - makeline-service `main.go`, `consumer.go`, `cosmosdb.go`
  - store-front and store-admin `nginx.conf`
  - virtual-customer and virtual-worker `main.rs`
  - `docker-compose.yml`, `azure.yaml`, `azd-hooks/predeploy.sh`, `infra/bicep`, `charts/aks-store-demo/templates`
- Learn:
  - Ingress in Azure Container Apps: Protocol types, Additional TCP ports
  - Configure ingress for your app: Ingress settings
  - Communicate between container apps: Call a container app by name
  - Health probes in Azure Container Apps: Restrictions
  - Containers in Azure Container Apps: vCPU and memory allocation requirements
  - Managed identities in Azure Container Apps: Configure managed identities
  - Authenticate Azure-hosted Go apps using a system-assigned managed identity
  - Authenticate Go apps during local development using developer accounts
  - Troubleshoot common deployment failures in Azure Container Apps: App starts with missing configuration
  - Authenticate and authorize an application with Microsoft Entra ID to access Azure Service Bus entities: Azure built-in roles
  - Connect to Azure Cosmos DB for NoSQL using role-based access control: Grant data plane role-based access
  - Overview of the Azure Service Bus emulator: Choosing the right connection string
  - Linux-based emulator vNext: Running
