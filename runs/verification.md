# Verification, 2026-11-10

Deployment in resource group aca-store, westeurope, images 2.2.0.

## Run 1: environment creation

- `az containerapp env create` took about 20 minutes (started 18:58, completed 19:18 local time).
- First backend failed: `ContainerAppInvalidIngressAdditionalPortMappings ... targetPort must be unique` when the additional port mapping repeated the main target port.

## Runs 2 and 3: CLI YAML path

- `az containerapp create --yaml` for store-front returned HTTP 400 "The JSON value could not be converted to System.Boolean". The request body from `--debug` was valid. The same app created with flags or a direct ARM PUT (api-version 2024-03-01) succeeded. deploy.sh uses the ARM PUT.

## Run 4: role assignments on first start (UTC)

- makeline-service: `Unauthorized access. 'Listen' claim(s) are required` from 18:29:51 to 18:31:47. Connected at 18:31:52. `Inserted 1 documents into database` at 18:34:03.
- order-service: `Unauthorized access. 'Send' claim(s) are required`, HTTP 500 to virtual-customer, last seen 18:33:27.
- Both recovered without a restart.

## Run 4: front ends without port mappings

- store-front `/health` 200, `/api/products` 504. The image proxies to `product-service:3002`; internal HTTP ingress serves 80 and 443 only.

## Run 5: backends with additional port mappings

- store-front `GET /api/products` 200 with product list.
- store-front `POST /api/orders` 201.
- store-admin `GET /api/products` 200, `GET /api/makeline/order/fetch` 200 with orders.
- virtual-customer: orders sent with `201 Created`. virtual-worker: `Order 37630 processed`.
