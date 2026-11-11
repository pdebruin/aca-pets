# AKS and Container Apps: developer experience

## Why

Demonstrate the difference in developer experience for the same 7 application images on AKS and Azure Container Apps (ACA).

## How

We took the existing pet store YAML that works on AKS (aca-store.yaml) and made the components work on ACA with a bash script with inline YAML (deploy.sh).

- Both run the same 7 images: store-front, store-admin, order-service, makeline-service, product-service, virtual-customer, virtual-worker.
- On AKS, the queue and database are RabbitMQ and DocumentDB, running in the cluster. ACA uses Service Bus and Cosmos DB for the queue and database. AKS could use the same services.

## What

On AKS, the workload runs as Kubernetes objects inside the cluster and is not visible as Azure resources. On ACA, each app is an Azure resource.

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

The cluster as seen in aks-inspector: 3 nodes and 56 pods. 9 pods are the store; the rest are system pods, node agents and ingress controllers. The cluster owner is responsible for everything running in the cluster.

![aks-inspector node view](images/aks-inspector-nodes.png)

### ACA

One resource group, 11 resources.

aca-store:

- 1 Container Apps environment
- 7 container apps
- 1 Cosmos DB account
- 1 Service Bus namespace
- 1 Log Analytics workspace

Configuration inside the resources:

- 7 container app specs (image, env vars, ingress, identity)
- 3 role assignments
- 1 Service Bus queue
- 1 Cosmos DB database with 1 container

![ACA resource group](images/aca-resource-group.png)

## Compute cost

AKS bills for the nodes, whatever runs on them. ACA on the consumption plan bills per app replica. For this workload: AKS about $340 a month, ACA about $200 a month.

Monthly retail list price in USD, westeurope, 730 hours, no free grant. All apps are pinged continuously, so all Container Apps replicas bill at the active rate.

AKS: $335.80

- 3 Standard_D2s_v3 Linux nodes at $0.12 per hour: $262.80
- Standard tier at $0.10 per hour: $73.00

ACA: $196.10

- 1.75 vCPU at $0.000034 per vCPU-second: $156.37
- 3.5 GiB at $0.000004 per GiB-second: $36.79
- 5.3 million external requests to store-front and store-admin (one per second each) at $0.56 per million: $2.94

Source: Azure Retail Prices API, Billing in Azure Container Apps.
