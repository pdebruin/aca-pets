# ACA pets

An AI-assisted port of the [AKS Store Demo](https://github.com/Azure-Samples/aks-store-demo) to Azure Container Apps, to compare the developer experience on AKS and Container Apps for the same application components.

## Contents

- [aks-aca-one-pager.md](aks-aca-one-pager.md): the comparison of resources and compute cost.
- [investigation.md](investigation.md): the design, the AKS to Container Apps mapping, and the deployment findings.
- [aca-store.yaml](aca-store.yaml): the AKS deployment.
- [deploy.sh](deploy.sh): the Container Apps deployment.
- [runs/](runs/): deployment logs and verification.
- [images/](images/): portal and aks-inspector screenshots.

## Deploy to Container Apps

Requires the Azure CLI, logged in with rights to create resources and role assignments.

```bash
./deploy.sh
```

This creates resource group `aca-store` in westeurope (override with `RG` and `LOCATION`) with a Container Apps environment, 7 container apps, a Service Bus namespace, a Cosmos DB account and a Log Analytics workspace. The script prints the store-front and store-admin URLs. The first run takes about 20 minutes, mostly for the environment.

Remove everything:

```bash
az group delete -n aca-store
```

## Deploy to AKS

```bash
kubectl create namespace pets
kubectl apply -n pets -f aca-store.yaml
```
