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
| Terraform (staging) and deploy pipeline | Done: applied, deployed through GitHub Actions, then destroyed |

### Bonus work (added after submission)
The version submitted for the assessment is tagged `submission-v1`. The items below were added afterwards.

| Area | State |
|---|---|
| Monitoring on Kubernetes (kube-prometheus-stack) | Done: existing stack in the local kind cluster, wired to the app with a `PodMonitor`, see [Bonus: Monitoring on Kubernetes](#bonus-monitoring-on-kubernetes-kube-prometheus-stack) |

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

Final image size: **244MB** (`docker images devops-careguide`, Alpine based, multi-stage, production dependencies only).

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

What it creates: one EC2 instance (Amazon Linux 2023, IMDSv2 required, encrypted disk) in the default VPC, a security group that allows only port 80, an instance role limited to SSM and one CloudWatch log group, the log group with a retention period, the GitHub OIDC provider and a deploy role. State is in S3 with versioning and native state locking (`use_lockfile`). Staging and production use the same code with different `.tfvars` files.

The instance has no SSH. Access and deployments go through SSM.

### Evidence
Resources were applied, tested and then destroyed to avoid cost. The AWS resources no longer exist.

| Evidence | File |
|---|---|
| Clean plan, state and outputs | `docs/terraform-plan.png` |
| Destroy output | `docs/terraform-destroy.png` |
| EC2 instance running | `docs/aws-ec2.png` |
| App on the instance, `/` | `docs/ec2-app-root.png` |
| App on the instance, `/health` | `docs/ec2-app-health.png` |
| Container logs in CloudWatch | `docs/aws_logs.png` |

![EC2 instance](docs/aws-ec2.png)
![App root](docs/ec2-app-root.png)
![App health](docs/ec2-app-health.png)
![CloudWatch logs](docs/aws_logs.png)
![Successful Deploy proof](docs/deploy-run.png)

## Pipeline configuration
No long-lived secrets. `GITHUB_TOKEN` pushes to GHCR, and AWS access uses OIDC.
Set these repository **variables** (Settings, Secrets and variables, Actions):

| Variable | Source |
|---|---|
| AWS_ROLE_ARN | `terraform output deploy_role_arn` |
| AWS_REGION | ap-south-1 |
| INSTANCE_ID | `terraform output instance_id` |

The GHCR package must be public so that EC2 can pull it without a token.

The `deploy` job runs only when `AWS_ROLE_ARN` is set. After the AWS resources were destroyed I removed these variables, so the job is skipped and the pipeline stays green. Build and push still run on every merge to `main`.

### Pipeline evidence
![Deploy run](docs/deploy-run.png)
![Deploy through SSM](docs/deploy_through_ssm.png)
![Layer cache in the second run](docs/build-cache.png)
![Image tags and platforms in GHCR](docs/ghcr-tags.png)

### Problem I hit: OIDC `sub` claim
The first deploy failed with `Not authorized to perform sts:AssumeRoleWithWebIdentity`, although the role ARN, region, provider and audience were correct. For repositories created after July 2026, GitHub puts immutable owner and repository IDs into the `sub` claim (`repo:owner@id/repo@id:ref:refs/heads/main`), so my trust policy for `repo:owner/repo:ref:refs/heads/main` no longer matched. I checked the provider and the policy first, then changed the condition to `StringLike` with both formats and pinned the IDs in `staging.tfvars`. The second run passed.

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
### Rolling update and rollback

All commands run against the `careguide` namespace of the local kind cluster. The container is named `app`.

**1. Rolling update from 1.0.0 to 2.0.0**

```bash
kubectl -n careguide set image deployment/devops-careguide app=devops-careguide:2.0.0
kubectl -n careguide rollout status deployment/devops-careguide
```

Output (trimmed):

```
deployment.apps/devops-careguide image updated
Waiting for deployment "devops-careguide" rollout to finish: 1 old replicas are pending termination...
deployment "devops-careguide" successfully rolled out
```

**2. Zero-downtime check**

While the update ran, a busybox pod inside the cluster called the Service (not a port-forward, which pins to one pod) twice per second:

```bash
kubectl -n careguide run loadtest --image=busybox:1.37 -- sh -c 'while true; do wget -qO- -T 2 http://devops-careguide/ || echo FAIL; echo; sleep 0.5; done'
```

| Result | Value |
|---|---|
| Requests sent | 237 |
| Failed requests | **0** |
| Served by `1.0.0` | 124 |
| Served by `2.0.0` | 113 |

Both versions answered requests during the rollout, and none failed. `maxUnavailable: 0` and the readiness probe on `/health` keep the old pods serving until the new ones are ready.

**3. Rollback**

```bash
kubectl -n careguide rollout undo deployment/devops-careguide
kubectl -n careguide rollout status deployment/devops-careguide
kubectl -n careguide get deploy devops-careguide -o jsonpath="{.spec.template.spec.containers[0].image}"
```

Output (trimmed):

```
deployment.apps/devops-careguide rolled back
deployment "devops-careguide" successfully rolled out
devops-careguide:1.0.0
```

Notes:

- kubectl warns that `rollout undo` does not update the `last-applied-configuration` annotation, because the Deployment was created with `kubectl apply`. In production I would roll back by reverting the commit in Git and re-applying (GitOps), so the repository stays the source of truth.
- The rollback was verified by the image tag, not under load. The load test covers the forward update only.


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

**Tested:** the successful deploy path through SSM (see the evidence above). **Not tested:** the automatic rollback branch of `deploy.sh` on a real failing image. The logic is there (restore the previous image and check `/health` again), but I did not have time to break a release on purpose, so treat it as unproven.

## Security
Non-root container, read-only root filesystem, dropped capabilities in Kubernetes. No SSH, IMDSv2 required, encrypted disk. OIDC instead of access keys, instance role limited to SSM and one log group. Only port 80 is open on EC2. Traffic is plain HTTP; TLS is not configured.

## Estimated monthly AWS cost (ap-south-1, rough)
| Setup | Items | USD |
|---|---|---|
| As deployed | t3.micro, public IPv4, small EBS, logs, state | about 13 |
| Production | 2 x t3.small, ALB, public IPv4, EBS, logs | about 65 |

Check the AWS Pricing Calculator before relying on these numbers.

## With more time
Run the rollback on a deliberately broken image, use a non-root identity with MFA instead of the root user in the AWS console, HTTPS with a load balancer, two instances or ECS, Alertmanager with Slack, image signing and SBOM, pinning actions and base images by SHA, protected production environment with approval.

## Use of AI
I used AI tools during this task, as the task allows.

| Tool | Used for |
|---|---|
| Claude (free plan, Sonnet 5.5) | Planning the steps, explaining concepts, and drafting much of the code and configuration: the metrics module, tests, Dockerfile, CI workflows, observability stack, Kubernetes manifests, health script, Terraform and this README. It also helped me debug the Trivy findings and the OIDC `sub` claim failure. |
| OpenCode with NVIDIA Nemotron 3 Ultra (free) | A second opinion for code review and for re-checking configuration. |

I ran every step myself on my own machine and AWS account, read the errors, and fixed what failed. The Trivy findings, the OIDC trust policy problem and the screenshots come from my own runs. I can explain every part of the submission. I did not run the automatic rollback in `deploy.sh` on a failing image, which is stated above.


## Bonus: Monitoring on Kubernetes (kube-prometheus-stack)

The `kube-prometheus-stack` Helm chart (release `monitoring`, namespace `monitoring`) was already running in my local kind cluster from earlier practice. For this task I connected it to the app. The stack itself is not part of the assessment deliverable.

Install (for reference):

```bash
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
helm install monitoring prometheus-community/kube-prometheus-stack -n monitoring --create-namespace
```

Scraping the app: `k8s/monitoring/podmonitor.yaml` is a `PodMonitor` that tells the Prometheus operator to scrape `/metrics` on the pods labelled `app=devops-careguide`. The `release: monitoring` label is required, because the chart's Prometheus only selects monitors carrying it. I used a `PodMonitor` instead of a `ServiceMonitor` so the existing Service manifest stays unchanged.

```bash
kubectl apply -f k8s/monitoring/podmonitor.yaml
```

Prometheus targets: both pods are `UP`.

![Targets](docs/prometheus-targets-careguide.png)

Request rate, error rate and p95 latency from the app's own metrics (`http_requests_total`, `http_request_errors_total`, `http_request_duration_seconds`), under a small in-cluster load:

![Request rate](docs/k8s-prom-request-rate.png)
![Error rate](docs/k8s-prom-error-rate.png)
![Latency p95](docs/k8s-prom-latency-p95.png)