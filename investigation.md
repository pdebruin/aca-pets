# Running the AKS Store Demo on Azure Container Apps

## Goal

Test the claim that the average developer shouldn't have to deal with networking and storage details at the AKS level. The workload is the AKS Store Demo as defined in aca-store.yaml. The focus is the developer workflow: run locally, then integrate in a central dev/test environment on Container Apps.

Conclusion: the claim holds for this workload once the queue and database are managed services. What remains for the developer is identity, plus service URLs that lose their ports.

## Current state on AKS

Workload (aca-store.yaml):

- Backends: DocumentDB (MongoDB-compatible) and RabbitMQ, each a single-replica StatefulSet without volume claims.
- Services: order-service, makeline-service, product-service.
- Frontends: store-front and store-admin, each behind a LoadBalancer Service.
- Load generators: virtual-customer and virtual-worker.

Cluster footprint (aks-inspector screenshot, Node view):

- 3 nodes, 56 pods: 10 user, 19 system, 27 node agents.
- The store is 9 pods in the pets namespace, requesting 22m CPU and 662Mi memory in total.
- Each node runs 9 node agents (0.55 cores, 1.3 GiB per node). One of the three nodes runs no user pods.

## Target on Container Apps

### Resources

- A Container Apps environment of the standard (workload profiles) type, without a virtual network, plus a Log Analytics workspace.
- A Service Bus namespace with an `orders` queue and local auth disabled.
- A Cosmos DB for NoSQL account with database `orderdb` and container `orders`.

### Apps

| App | Ingress | Identity | Calls |
|---|---|---|---|
| store-front | external HTTP, target 8080 | none | order-service, product-service |
| store-admin | external HTTP, target 8081 | none | makeline-service, order-service, product-service |
| order-service | internal HTTP, target 3000 | system-assigned | Service Bus |
| makeline-service | internal HTTP, target 3001 | system-assigned | Service Bus, Cosmos DB |
| product-service | internal HTTP, target 3002 | none | |
| virtual-customer | none | none | order-service |
| virtual-worker | none | none | makeline-service |

### Role assignments

- order-service: Azure Service Bus Data Sender, scoped to the queue.
- makeline-service: Azure Service Bus Data Receiver, scoped to the queue, and Cosmos DB Built-in Data Contributor on the account.

## AKS to Container Apps mapping

| AKS | Container Apps |
|---|---|
| Nodes, node pool, node agents | Container Apps environment |
| App routing ingress and LoadBalancer Services | External ingress on store-front and store-admin |
| ClusterIP Services and CoreDNS | Internal ingress and built-in DNS (`http://<app-name>`) |
| DocumentDB and RabbitMQ pods | Cosmos DB and Service Bus |
| 7 store Deployments | 7 container apps |

## Workload changes

- Remove the DocumentDB and RabbitMQ StatefulSets, Services and Secrets, and the init container that waits for RabbitMQ.
- order-service: set `ORDER_QUEUE_HOSTNAME` to the namespace host (`<namespace>.servicebus.windows.net`) and `ORDER_QUEUE_NAME=orders`. Leave out username and password, so the code uses `DefaultAzureCredential`.
- makeline-service: set `USE_WORKLOAD_IDENTITY_AUTH=true`, `ORDER_QUEUE_HOSTNAME` or `AZURE_SERVICEBUS_FULLYQUALIFIEDNAMESPACE`, `ORDER_QUEUE_NAME`, `ORDER_DB_API=cosmosdbsql`, `ORDER_DB_URI` (Cosmos endpoint), `ORDER_DB_NAME`, `ORDER_DB_CONTAINER_NAME`, `ORDER_DB_PARTITION_KEY`, `ORDER_DB_PARTITION_VALUE`.
- Service URLs lose their ports: HTTP ingress is reachable only on 443, and optionally 80. That covers `ORDER_SERVICE_URL`, `MAKELINE_SERVICE_URL` and `AI_SERVICE_URL`. The store-front and store-admin images have the backend ports built in, so they need image changes.
- Drop the exec probes on virtual-customer and virtual-worker. Keep the HTTP and TCP probes.
- Size per app from the fixed CPU and memory combinations. The smallest is 0.25 cores and 0.5Gi, so 7 apps need at least 1.75 cores and 3.5Gi. On AKS the store requests 22m and 662Mi.

## Developer workflow

### Local

- docker-compose.yml in the aks-store-demo repo builds all services from source and runs DocumentDB and RabbitMQ. This is the fast inner loop.
- To test the Azure code path, run the services locally against a shared dev Service Bus and Cosmos DB. `DefaultAzureCredential` picks up the developer's `az login`. Each developer needs the same data roles as the apps.
- The Service Bus emulator authenticates with a static connection string, and the Cosmos DB vNext emulator doesn't enforce authentication. Neither one exercises the identity path.

### Central dev/test on Container Apps

- The target above, deployed per branch or shared. This is the first place where the full combination of Service Bus, Cosmos DB and system-assigned identity runs.
- Order of deployment: create the apps with system-assigned identity, then assign roles to each app's principal. makeline-service retries its database connection 10 times in the background.
- Role changes can take up to about 24 hours to reach an app that has already cached its authorization data. Assign roles before the first calls, or expect a delay.

## Reuse from aks-store-demo

- `infra/bicep/servicebus.bicep` and `infra/bicep/cosmosdb.bicep` create the backends. Service Bus has local auth disabled. Cosmos DB supports both the NoSQL and MongoDB kinds.
- The Helm chart confirms the env vars: `USE_WORKLOAD_IDENTITY_AUTH: "true"` on order-service and makeline-service, and `ORDER_DB_API: cosmosdbsql` on makeline-service.
- Needs new work: an azd service definition and hooks for Container Apps. `azure.yaml` deploys to AKS through Helm only.
- Needs changes in the reused modules:
  - roles go to each app's system-assigned principal, not to a single user-assigned workload identity
  - Data Sender and Data Receiver replace Data Owner
  - Cosmos DB Built-in Data Contributor replaces the custom role

## Open items

- ai-service: product-service points to it, but aca-store.yaml doesn't define it.
- The code findings are from aks-store-demo main. The image tags in aca-store.yaml may behave differently.
- The frontend image change for portless backend URLs.
- Whether the first revision of order-service and makeline-service starts cleanly before role assignments take effect.

## Sources

- aca-store.yaml (this folder).
- aks-inspector screenshot, Node view.
- aks-store-demo repository, main branch:
  - order-service README and `plugins/messagequeue.js`
  - makeline-service `main.go`, `consumer.go`, `cosmosdb.go`
  - store-front and store-admin `nginx.conf`
  - virtual-customer and virtual-worker `main.rs`
  - `docker-compose.yml`, `azure.yaml`, `infra/bicep`, `charts/aks-store-demo/templates`
- Learn:
  - Ingress in Azure Container Apps: Protocol types, Additional TCP ports
  - Configure ingress for your app: Ingress settings
  - Communicate between container apps: Call a container app by name
  - Health probes in Azure Container Apps: Restrictions
  - Containers in Azure Container Apps: vCPU and memory allocation requirements
  - Azure Container Apps express overview: Supported features
  - Managed identities in Azure Container Apps: Configure managed identities
  - Authenticate Azure-hosted Go apps using a system-assigned managed identity
  - Authenticate Go apps during local development using developer accounts
  - Troubleshoot common deployment failures in Azure Container Apps: App starts with missing configuration
  - Authenticate and authorize an application with Microsoft Entra ID to access Azure Service Bus entities: Azure built-in roles
  - Connect to Azure Cosmos DB for NoSQL using role-based access control: Grant data plane role-based access
  - Overview of the Azure Service Bus emulator: Choosing the right connection string
  - Linux-based emulator vNext: Running
