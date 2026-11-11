# AKS and Container Apps: developer experience

## Why

Demonstrate the difference in developer experience for exactly the same application components on AKS and Azure Container Apps (ACA).

## How

We took the existing pet store YAML that works on AKS (aca-store.yaml) and made the components work on ACA with a bash script with inline YAML (deploy.sh).

- Both run the same 7 images: store-front, store-admin, order-service, makeline-service, product-service, virtual-customer, virtual-worker.
- On AKS, the queue and database are RabbitMQ and DocumentDB, running in the cluster. On ACA, they are Service Bus and Cosmos DB.
- On ACA, order-service and makeline-service use a system-assigned managed identity. There are no passwords.

## What

### AKS

Two resource groups, 23 resources.

acns25811:

- 1 AKS cluster

Optional:
- 6 Prometheus rule groups 
- 1 Azure Monitor workspace
- 2 data collection endpoints 
- 2 data collection rules 

MC_acns25811_aksacns25811_westeurope:

- 1 virtual machine scale set (3 nodes)
- 1 virtual network
- 1 network security group
- 1 load balancer
- 5 public IP addresses
- 2 managed identities

![AKS resource group](images/aks-resource-group.png)

![AKS node resource group](images/aks-node-resource-group.png)

Kubernetes namespace pets, 19 objects:

- 7 Deployments
- 2 StatefulSets
- 7 Services
- 2 Secrets
- 1 ConfigMap

The cluster as seen in aks-inspector: 3 nodes, 56 pods, of which 9 are the store.

![aks-inspector node view](images/aks-inspector-nodes.png)

### ACA

One resource group, 11 resources.

aca-store:

- 1 Container Apps environment
- 7 container apps
- 1 Cosmos DB account
- 1 Service Bus namespace
- 1 Log Analytics workspace

![ACA resource group](images/aca-resource-group.png)

## Compute cost

Monthly retail list price in USD, westeurope, 730 hours, no free grant. All apps are pinged continuously, so all Container Apps replicas bill at the active rate.

AKS: $335.80

- 3 Standard_D2s_v3 Linux nodes at $0.12 per hour: $262.80
- Standard tier at $0.10 per hour: $73.00

ACA: $196.10

- 1.75 vCPU at $0.000034 per vCPU-second: $156.37
- 3.5 GiB at $0.000004 per GiB-second: $36.79
- 5.3 million external requests to store-front and store-admin (one per second each) at $0.56 per million: $2.94

Source: Azure Retail Prices API, Billing in Azure Container Apps.
