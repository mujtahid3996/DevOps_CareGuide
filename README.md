# DevOps CareGuide

A small Node.js service taken from source to a containerised, tested, scanned, deployed and observable state.

## Status
| Area | State |
|---|---|
| App, tests, Docker, Compose | Done and run locally |
| PR pipeline (lint, test, hadolint, shellcheck, Trivy) | Done and passing |
| Observability stack | Done and run locally |
| Kubernetes | Done and run on a local kind cluster |
| Health script | Done |
| Terraform and deploy pipeline | TODO: update after apply |

## Prerequisites
Docker Desktop (with Kubernetes, kind), Node.js 24, kubectl, Terraform >= 1.10, AWS CLI.

## Run locally
```bash
docker compose up -d --build          # app on http://localhost:8080
cp .env.example .env                  # set the Grafana password
docker compose -f docker-compose.yml -f docker-compose.monitoring.yml up -d --build
```
Grafana: http://localhost:3000, login from `.env`. Dashboards: Application, Host, Containers.

| Variable | Default | Meaning |
|---|---|---|
| PORT | 8080 | Listen port |
| LOG_LEVEL | info | error, warn, info, debug |
| APP_ENV | development | Environment name |
| APP_VERSION | 1.0.0 | Reported by `/` |

Final image size: TODO (`docker images devops-careguide`)

## Tests
```bash
cd app && npm ci && npm run lint && npm test
```

## Health script
```bash
bash scripts/system_health.sh --cpu 90 --mem 85 --disk 80 [--json]
```
Exit codes: 0 healthy, 1 warning, 2 critical or script error. Logs rotate at 1 MB, 5 copies.
To run every 5 minutes on a Linux server:
```bash
sudo install -m 755 scripts/system_health.sh /usr/local/bin/
sudo cp scripts/systemd/system-health.* /etc/systemd/system/
sudo systemctl daemon-reload && sudo systemctl enable --now system-health.timer
```

## Terraform
Create the state bucket once, with versioning:
```bash
aws s3api create-bucket --bucket <bucket> --region ap-south-1 --create-bucket-configuration LocationConstraint=ap-south-1
aws s3api put-bucket-versioning --bucket <bucket> --versioning-configuration Status=Enabled
cd terraform
terraform init -backend-config=bucket=<bucket> -backend-config=key=staging/terraform.tfstate -backend-config=region=ap-south-1
terraform plan -var-file=staging.tfvars -out=tfplan
terraform apply tfplan
terraform destroy -var-file=staging.tfvars
```
For production use `production.tfvars`, another state key and `init -reconfigure`.

## Pipeline configuration
No long-lived secrets. `GITHUB_TOKEN` pushes to GHCR, and AWS access uses OIDC.
Set these repository **variables** (Settings, Secrets and variables, Actions):

| Variable | Source |
|---|---|
| AWS_ROLE_ARN | `terraform output deploy_role_arn` |
| AWS_REGION | ap-south-1 |
| INSTANCE_ID | `terraform output instance_id` |

The GHCR package must be public so that EC2 can pull it without a token.

## Kubernetes
```bash
docker build -t devops-careguide:1.0.0 ./app
kubectl apply -f k8s/namespace.yaml
kubectl -n careguide create secret generic app-secret --from-literal=APP_SECRET=<value>
kubectl apply -k k8s
kubectl -n careguide port-forward svc/devops-careguide 8081:80
```
The HPA needs metrics-server (on kind, add `--kubelet-insecure-tls`). The Ingress needs an ingress controller, otherwise use the port-forward above.

The Secret is created from the command line and is never committed. The app does not use it yet; it shows the mechanism.

### Rolling update and rollback
```bash
docker build --build-arg APP_VERSION=2.0.0 -t devops-careguide:2.0.0 ./app
kubectl -n careguide set image deploy/devops-careguide app=devops-careguide:2.0.0
kubectl -n careguide rollout status deploy/devops-careguide
kubectl -n careguide rollout undo deploy/devops-careguide
```
Output:
```
Waiting for deployment "devops-careguide" rollout to finish: 1 out of 2 new replicas have been updated...
Waiting for deployment "devops-careguide" rollout to finish: 1 old replicas are pending termination...
deployment "devops-careguide" successfully rolled out
deployment.apps/devops-careguide rolled back
```
Zero-downtime check (in-cluster request loop during the update): TODO add FAIL count.

### Changes for EKS
AWS Load Balancer Controller for ingress, External Secrets with AWS Secrets Manager, Karpenter or Cluster Autoscaler for nodes, IRSA or Pod Identity for IAM, images in ECR, replicas spread across availability zones with a PodDisruptionBudget.

## Architecture
```mermaid
flowchart LR
  dev[Commit / PR] --> ci[Lint, test, hadolint, shellcheck, Trivy]
  ci --> main[Merge to main] --> build[Multi-arch build] --> ghcr[(GHCR)]
  build --> ssm[SSM deploy + health check] --> ec2[EC2 container] --> cw[(CloudWatch Logs)]
  ghcr --> ec2
  dev --> k8s[Local kind: Deployment, Service, HPA]
  subgraph obs[Observability, Docker Compose]
    app[App /metrics] --> prom[Prometheus]
    node[Node Exporter] --> prom
    cad[cAdvisor] --> prom
    logs[Container logs] --> alloy[Alloy] --> loki[Loki]
    prom --> graf[Grafana]
    loki --> graf
  end
```

## Observability
![Application](docs/Application.png)
![Host](docs/Host.png)
![Containers](docs/containers.png)

Retention: Prometheus 7 days, Loki 7 days.

**Labels:** only `level` is extracted as a Loki label because it has few values. `path` and `status` are structured metadata, so they can be filtered without creating many streams. Metric labels use `route` with unknown URLs grouped as `other`.

| Alert | Threshold | For | Reason |
|---|---|---|---|
| AppDown | up == 0 | 1m | Four missed scrapes, not a single blip |
| HighErrorRate | 5xx > 5% | 5m | Sustained user impact |
| HighLatencyP95 | > 500 ms | 5m | Normal latency is a few ms |
| HostDiskUsageHigh | > 80% | 10m | Time to act before the disk is full |
| ContainerMemoryNearLimit | > 90% of limit | 5m | OOM kill is close |

Alerts are visible in Prometheus and Grafana; no notification channel is configured.

**Investigating an error spike:** on the Application dashboard note when the 5xx line rose. In the logs panel on the same time range, filter `{service="app"} | status >= 500` and see which `path` fails. Then check the Containers dashboard (memory near limit, restarts) and the Host dashboard (CPU, disk). Compare with the time of the last deployment and roll back if they match.

**Host access:** Node Exporter mounts `/` read-only and uses the host PID namespace. cAdvisor runs privileged with read-only host mounts to read cgroups. Alloy mounts the Docker socket; read-only mounting does not restrict the Docker API, so treat it as privileged. Only the app and Grafana publish ports.

**Limits of this setup:** on Docker Desktop, host metrics describe the Linux VM, and network metrics describe the exporter's own namespace.

## Design decisions
- **Alpine over distroless:** a shell and wget make health checks and debugging simple, at the cost of a larger attack surface. npm is removed from the runtime image.
- **Trivy gate:** it blocked the pipeline on three CRITICAL findings, fixed by upgrading OpenSSL and removing npm. The action is pinned to 0.35.0 after the March 2026 tag compromise.
- **EC2 over ECS or EKS:** cheapest and enough for one container. ECS would be the next step for availability.
- **Tags:** commit SHA for exact deploys and rollback, semantic version from `package.json` for people. The version tag is overwritten until the version is bumped.
- **GHCR over ECR:** works with `GITHUB_TOKEN`, so no extra credentials.

## Deployment and rollback
A PR must pass all checks, then merges to `main`. The pipeline builds, pushes and runs `deploy.sh` over SSM. The script keeps the previous image, checks `/health`, and restores the previous image on failure. Manual rollback: run `deploy.sh <old-sha>` through SSM. A single instance has a few seconds of downtime during a deploy.

## Security
Non-root container, read-only root filesystem, dropped capabilities in Kubernetes. No SSH, IMDSv2 required, encrypted disk. OIDC instead of access keys, instance role limited to SSM and one log group. Only port 80 is open on EC2. Traffic is plain HTTP; TLS is not configured.

## Estimated monthly AWS cost (ap-south-1, rough)
| Setup | Items | USD |
|---|---|---|
| As deployed | t3.micro, public IPv4, small EBS, logs, state | about 13 |
| Production | 2 x t3.small, ALB, public IPv4, EBS, logs | about 65 |

Check the AWS Pricing Calculator before relying on these numbers.

## With more time
HTTPS with a load balancer, two instances or ECS, Alertmanager with Slack, image signing and SBOM, pinning actions and base images by SHA, protected production environment with approval.

## Use of AI
I used Claude for planning, explanations, code review and much of the code and configuration, including the metrics module, tests, pipeline, observability stack, Kubernetes manifests, health script, Terraform and this README draft. I ran the steps myself and fixed issues as they came up.
