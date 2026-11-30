# LearningSteps Evolution

LearningSteps Evolution is my cloud engineering capstone. I took [Cybersteps’ LearningSteps API](https://github.com/CyberstepsDE/learningsteps), a FastAPI journal for recording what I worked on, what I struggled with, and what I plan to learn next, and built an automated delivery and operations workflow around it on Azure.

A push to `master` builds and scans a Docker image, publishes it to Azure Container Registry (ACR), and updates the image reference that Flux watches. Azure Kubernetes Service (AKS) runs the API, which connects to private PostgreSQL using Microsoft Entra Workload Identity. Prometheus and Grafana show live request rate and latency.

## Architecture

```mermaid
flowchart TB
    Source["Source branch: master"] --> CI["GitHub Actions"]
    CI -->|Pushes scanned image| ACR["Azure Container Registry"]
    CI -->|Commits image tag| Deploy["Deployment branch: deploy"]
    Deploy -->|Reconciled by Flux| API["FastAPI on AKS"]
    ACR -->|Pulled by kubelet| API
    Client["Client"] --> LB["Azure Load Balancer"]
    LB --> API
    API -->|Private DNS, TLS and Entra token| DB["Azure PostgreSQL Flexible Server"]
    API -->|Exposes /metrics| Prometheus["Prometheus"]
    Prometheus --> Grafana["Grafana"]
```

| Location | Purpose |
| --- | --- |
| [`api/`](api/) | FastAPI source, Python dependencies, and the non-root Docker image |
| [`infra-terraform/`](infra-terraform/) | Azure infrastructure, Kubernetes service accounts, database bootstrap, and Flux configurations |
| [`infra-terraform/bootstrap/`](infra-terraform/bootstrap/) | Storage and RBAC for the Terraform remote state backend |
| [`infra-terraform/github-id/`](infra-terraform/github-id/) | Entra application, service principal, federated credential, and ACR writer role for GitHub Actions |
| [`.github/workflows/auditor.yml`](.github/workflows/auditor.yml) | Build, scan, publish, and update the deployment image tag |
| [`deploy:k8s-manifests/`](https://github.com/Tsuba13/LearningSteps_Evolution/tree/deploy/k8s-manifests) | Live desired state for the API Deployment and Service |
| [`deploy:monitoring-manifests/`](https://github.com/Tsuba13/LearningSteps_Evolution/tree/deploy/monitoring-manifests) | Monitoring Helm release, PodMonitor, and versioned Grafana dashboard |

## Infrastructure and identity

I split Terraform into three roots to handle the order of dependencies. The bootstrap root uses local state to create a private blob container in a zone-redundant storage account. The application and GitHub identity roots then use the same container with separate state keys and authenticate to it through Entra ID. The original import exercise brought manually created resources under Terraform management. The final bootstrap configuration creates the backend directly. [Backend bootstrap](infra-terraform/bootstrap/) · [Application backend](infra-terraform/az-tfstate.tf) · [GitHub identity backend](infra-terraform/github-id/az-tfstate.tf)

The VNet has separate subnets for AKS nodes and PostgreSQL. PostgreSQL Flexible Server 17 uses a delegated subnet and a private DNS zone linked to that VNet, so AKS can resolve the database hostname to a private address. The public LoadBalancer exposes the demo API on port 80, forwarding to the container’s port 8000. Kubernetes RBAC and an IP allowlist protect the separate AKS management endpoint. [Networking](infra-terraform/networking.tf) · [PostgreSQL](infra-terraform/postgres.tf) · [AKS](infra-terraform/aks.tf)

| Identity | Access |
| --- | --- |
| GitHub Actions service principal | Federates with the `master` branch through OIDC and has Repository Writer access at the ACR scope. |
| AKS control plane identity | Manages networking on the AKS subnet through a scoped Network Contributor role. |
| AKS kubelet identity | Pulls images using a Repository Reader role with an ABAC condition for the `learningsteps` repository. |
| `db-bootstrap` workload identity | Connects as the PostgreSQL Entra administrator to set up the schema and application role. |
| `learningsteps-api` workload identity | Connects as the application’s PostgreSQL role with CRUD privileges on the `entries` table. |

Terraform provisions the database and runs a one-off Kubernetes Job inside AKS, where the private server is reachable. The Job runs a versioned Python script that creates the table and indexes, validates the app role’s Entra mapping, and grants `SELECT`, `INSERT`, `UPDATE`, and `DELETE`. The running API receives the database host and role from a Terraform-managed ConfigMap. It acquires a short-lived Entra token when opening a PostgreSQL connection with TLS. This is why the Azure deployment needs neither a database password nor a Key Vault secret for the connection. [Bootstrap Job](infra-terraform/db-bootstrap.tf) · [Bootstrap script](infra-terraform/db-bootstrap.py) · [Connection code](api/repositories/postgres_repository.py)

## Delivery and security gates

1. **Authenticate and check the source.** A GitHub-hosted runner signs in to Azure using OIDC. Trivy scans the `master` checkout for vulnerabilities, secrets, and misconfigurations with a **HIGH/CRITICAL** threshold. Ruff checks the Python code.
2. **Build and publish.** Docker builds the image from a slim Python 3.14 base and tags it with the source commit SHA. The Trivy image scan uses a **CRITICAL** threshold. ACR receives the image after the checks pass.
3. **Update the desired state.** A second job commits the image tag to `deploy`. The job serializes branch updates and checks Git ancestry to keep an older rerun from replacing a newer build.
4. **Reconcile in AKS.** Flux watches `deploy` and applies the Deployment change from the cluster side. GitHub-hosted runners only need to reach Azure for the image push and GitHub for the manifest update. When changing a Service or monitoring manifest, I commit that YAML to `deploy` explicitly. The workflow updates the image reference only. [Workflow](.github/workflows/auditor.yml) · [Flux configuration](infra-terraform/flux.tf)

The API container runs as UID/GID `10001`, uses a read-only root filesystem, drops Linux capabilities, and disables privilege escalation. The state storage account has a targeted Trivy exception for its network exposure check so it can be reached from my changing home IP. The blob container is private and Terraform uses Entra authorization for blob access. [Dockerfile](api/Dockerfile) · [Live Deployment](https://github.com/Tsuba13/LearningSteps_Evolution/blob/deploy/k8s-manifests/deployment.yaml) · [Storage configuration](infra-terraform/bootstrap/resource-create.tf)

## Observability

FastAPI exposes a request counter and a request-duration histogram at `/metrics`. The middleware excludes the scrape endpoint from its measurements, so Prometheus polling does not inflate the charts. A PodMonitor selects the API pods by label and scrapes their named `http` port. Prometheus and Grafana are installed by Flux through `kube-prometheus-stack`. The API reconciliation is namespace-scoped. Monitoring uses a separate cluster-scoped configuration because the chart installs cluster-wide resources, including CRDs. [Metrics code](api/main.py) · [Monitoring manifests](https://github.com/Tsuba13/LearningSteps_Evolution/tree/deploy/monitoring-manifests)

The **LearningSteps API** dashboard is provisioned from a ConfigMap in Git. It shows **requests per second** and **average response time**. Average latency divides the rate of accumulated request time by the rate of completed requests, giving each request equal weight across scraped pods. With AKS access, open the dashboard at `http://localhost:3000` through the tunnel below and send a few requests through Swagger.

```bash
kubectl -n monitoring port-forward svc/monitoring-grafana 3000:80
```

## Challenges and what I changed

| Challenge | Resolution and lesson |
| --- | --- |
| Terraform could not initialize a backend that it had yet to create. Blob access then returned `403 AuthorizationPermissionMismatch`. | I created the backend from a local-state root first and assigned **Storage Blob Data Contributor** at container scope. Managing an Azure resource and reading its stored data require separate permissions. |
| Subscription availability and regional policy blocked the database and cluster deployment. | I placed the VNet, PostgreSQL, and AKS in West Europe and scoped the location policy exemption by region, resource type, and deployment principal. |
| A home IP change blocked access to the AKS management endpoint. | I updated the allowlist. During the rebuild, I also refreshed kubeconfig after recreating AKS because the old endpoint was stale. |
| Trivy stopped a build on HIGH Kubernetes misconfigurations before the ACR push. | I hardened the API pod and reran CI. The failed run demonstrated that the scan could block delivery. |
| Flux reported `Ready=True` while the new change was still missing. Monitoring later failed with `Forbidden`. | I checked the reconciled Git revision and deployed image SHA alongside readiness. I moved monitoring to its own Flux configuration so the API reconciler could keep namespace-scoped permissions. |
| The rebuilt API pulled its image but stayed in `CreateContainerConfigError`. | Pod events identified a ConfigMap that had been created manually. I added it to Terraform and removed the duplicate Namespace manifest from the branch Flux watches, giving Terraform ownership of both prerequisites. |

## Recovery and verification

For the recovery drill, I destroyed and rebuilt the main application stack while retaining the Terraform state backend. The school tenant denied deletion of the Entra app’s service principal, so I reused the app registration and principal and recreated their federated credential and ACR role. The rebuild ran in stages because the database Job depends on an image that lives in ACR.

1. Recreate ACR, restore the GitHub Actions identity’s access, and run the workflow to republish an image. Set `bootstrap_image_tag` to a published tag with the bootstrap dependencies.
2. Apply the regional policy exemption, bring up AKS and PostgreSQL, and refresh the local `KubernetesCluster` kubeconfig context. Finish the apply so Terraform can create the in-cluster prerequisites and run the bootstrap Job.
3. Check the Job, Flux revision, Deployment rollout, and Service. Open `/docs` at the assigned LoadBalancer address. Create an entry with `POST /entries` and read it back with `GET /entries`.

| Demo | What I observed |
| --- | --- |
| Continuous deployment | A change to the Swagger title appeared at the same public address after a push to `master`. |
| Infrastructure recovery | The bootstrap Job completed, Flux reconciled the manifests, and a new journal entry could be written and read on the rebuilt database. Azure assigned a new public IP. The drill tested infrastructure recreation with fresh data. |
| Monitoring | Prometheus returned the API pod’s time series, and both Grafana panels responded to traffic from Swagger. I verified monitoring after the recovery drill. |

For a separate Azure deployment, the Terraform roots, Actions variables, and Flux source contain settings tied to this project. Set your own backend and resource names, permitted AKS management IP, Entra federated subject, and `ExemptPrincipalObjectID` / `ExemptedLocation` inputs. The workflow reads `AZURE_CLIENT_ID`, `AZURE_TENANT_ID`, `AZURE_SUBSCRIPTION_ID`, and `ACR_NAME` from GitHub Actions variables.

## Run the API locally

From the repository root, use Docker to run PostgreSQL and FastAPI on the same network. The sample password is for this local demo.

```bash
docker network create learningsteps-local
docker run -d --name learningsteps-db --network learningsteps-local \
  -e POSTGRES_USER=learningsteps -e POSTGRES_PASSWORD=local-demo-password \
  -e POSTGRES_DB=learningsteps \
  -v learningsteps-pgdata:/var/lib/postgresql/data postgres:17

# Wait for PostgreSQL to accept TCP connections before loading the schema.
until docker exec learningsteps-db pg_isready -h 127.0.0.1 -U learningsteps -d learningsteps; do
  sleep 1
done
docker exec -i learningsteps-db psql -v ON_ERROR_STOP=1 \
  -U learningsteps -d learningsteps < database_setup.sql

docker build -t learningsteps-api:local api/
docker run --rm --name learningsteps-api --network learningsteps-local \
  -e DATABASE_URL=postgresql://learningsteps:local-demo-password@learningsteps-db:5432/learningsteps \
  -p 127.0.0.1:8000:8000 learningsteps-api:local
```

Open [Swagger UI](http://localhost:8000/docs) and try `POST /entries` using the sample payload, then verify it with `GET /entries`. After sending requests, check the [Prometheus metrics endpoint](http://localhost:8000/metrics). The Docker volume retains journal entries across PostgreSQL container replacement.

## Demo scope

The AKS demo uses a single API replica behind a public HTTP LoadBalancer. The API has unauthenticated journal endpoints and uses demo data. Grafana is accessed through port-forwarding. Horizontal Pod Autoscaling, automated tests in CI, and a PostgreSQL health dashboard were deferred.
