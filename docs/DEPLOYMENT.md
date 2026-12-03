# DotnetContWithBlock: deployment guide (Docker and AWS EKS)

DotnetContWithBlock is an ASP.NET Core 6 Web API (`WebApi.csproj`, `net6.0`) with JWT authentication, a users controller and an EF Core in-memory database. This guide covers the container, Docker Compose, the registry push and the deployment to AWS EKS.

## 1. Prerequisites and system requirements

- Docker 20.10 or later (to build and run the image locally).
- AWS CLI v2, configured with `aws configure` or SSO.
- `kubectl` within one minor version of the cluster.
- `eksctl` (to create the cluster).
- IAM permissions: `ecr:*` on the repository (create, push), `eks:DescribeCluster`, and a cluster role mapping (access entry or `aws-auth`) that lets your IAM identity deploy to the cluster.
- A cluster with the AWS Load Balancer Controller installed (the Ingress uses the `alb` class).
- Sizing: each pod requests 250m CPU / 512Mi memory, limits 500m / 1Gi.
- .NET 6 SDK is needed only to build outside Docker (the image build uses the SDK image).

## 2. Container image notes

- Build stage: `mcr.microsoft.com/dotnet/sdk:6.0`. `WebApi.csproj` is copied and restored first, then one `dotnet publish` runs.
- Runtime stage: `mcr.microsoft.com/dotnet/runtime:6.0`. This image has no ASP.NET Core shared framework, so the application is published **self-contained** for `linux-x64` (`dotnet publish -c Release -r linux-x64 --self-contained true`) and the container starts the `./WebApi` executable.
- The container runs as non-root user `10001` and listens on **8080** (`ASPNETCORE_URLS=http://+:8080`). The port is no longer hard-coded in `Program.cs`; it comes from this variable.
- There is no `HEALTHCHECK` instruction: Kubernetes probes `GET /health`.
- The entry point uses the exec form, so the app receives SIGTERM and shuts down gracefully.

## 3. Health check endpoint

`/health` is added with `AddHealthChecks()` and `MapHealthChecks("/health")` (it answers `Healthy` with HTTP 200). It is anonymous, so it works with the JWT middleware. The liveness and readiness probes and the ALB health check use it.

## 4. Local setup with Docker Compose

```bash
export APPSETTINGS_SECRET='a-long-random-string-at-least-32-characters'
docker compose up --build
curl http://localhost:8080/health
```

Compose runs one service, `dotnetcontwithblock`, with `ASPNETCORE_ENVIRONMENT=Production` and `ASPNETCORE_URLS=http://+:8080`. The JWT secret is read from your shell (`AppSettings__Secret`). `./logs` and `appsettings.json` are mounted as volumes. No database service is needed: the application uses an EF Core in-memory database.

## 5. Build and push

Run from the repository root.

```bash
./scripts/build-push.sh      # Linux and macOS
scripts\build-push.bat       :: Windows
```

The script asks for the registry (1 AWS ECR, 2 Docker Hub), its details, then `IMAGE_TAG` (empty means `latest`), builds with `docker build -f Dockerfile -t <registry>/<repo>:<tag> .`, logs in and pushes. For ECR it logs in with `aws ecr get-login-password` and creates the repository when it is missing.

## 6. Deploying to AWS EKS

### Cluster setup and kubectl

```bash
eksctl create cluster --name my-cluster --region us-east-1 --nodes 2
aws eks update-kubeconfig --region us-east-1 --name my-cluster
kubectl cluster-info
```

Install the AWS Load Balancer Controller (Helm chart `eks/aws-load-balancer-controller`) with its IAM policy and service account.

### Run the deployment

```bash
./scripts/deploy-image.sh     # or scripts\deploy-image.bat
```

It asks for the region, the cluster name, the image URI and the application settings, then: configures kubectl, applies `namespace.yaml`, creates the Secret `dotnetcontwithblock-secrets` (key `AppSettings__Secret`, read without echo), replaces the placeholders in `deployment.yaml` (`{{IMAGE_URI}}`, `{{NAMESPACE}}`, `{{APPSETTINGS_REFRESHTOKENTTL}}`), applies the deployment, service and ingress, waits for the rollout and prints the ingress address. Note that the script rewrites `kubernetes/deployment.yaml` in place; restore the placeholders from version control before the next run.

### The manifests

- `kubernetes/namespace.yaml`: namespace `dotnetcontwithblock`.
- `kubernetes/deployment.yaml`: 2 replicas, container port 8080, environment (`ASPNETCORE_ENVIRONMENT`, `ASPNETCORE_URLS`, `AppSettings__RefreshTokenTTL`, and `AppSettings__Secret` from the Secret), resources, and liveness and readiness probes on `/health`.
- `kubernetes/service.yaml`: ClusterIP `dotnetcontwithblock-service`, port 80 to 8080.
- `kubernetes/ingress.yaml`: ALB ingress (`kubernetes.io/ingress.class: alb`, `scheme: internet-facing`, target type `ip`, health check path `/health`) for host `dotnetcontwithblock.example.com`. Change the host to your own domain.

### Rollback

```bash
kubectl rollout undo deployment/dotnetcontwithblock -n dotnetcontwithblock
```

## 7. Configuration and environment variables

| Variable | Purpose | Source |
|---|---|---|
| `ASPNETCORE_URLS` | Kestrel address, `http://+:8080` | Dockerfile, deployment |
| `ASPNETCORE_ENVIRONMENT` | `Production` | Dockerfile, deployment |
| `AppSettings__Secret` | JWT signing secret (required) | Kubernetes Secret / your shell |
| `AppSettings__RefreshTokenTTL` | refresh token lifetime in days, default 2 | deployment |
| `Logging__LogLevel__Default` | log level | compose |

`appsettings.json` holds an empty `AppSettings:Secret`; the application will not issue tokens until `AppSettings__Secret` is set.

## 8. Security considerations

- The secret is never in the image or the manifests: it lives in the Kubernetes Secret. Consider AWS Secrets Manager with the Secrets Store CSI driver.
- Use a long random JWT secret (32 characters or more) and rotate it.
- The container runs as non-root and the ALB terminates TLS: add an ACM certificate (`alb.ingress.kubernetes.io/certificate-arn`) and a `listen-ports` annotation for HTTPS.
- The CORS policy in `Program.cs` allows any origin with credentials. Restrict it for production.
- `Program.cs` adds a hard-coded test user (`test`) at start-up. Remove it before a real deployment.
- `System.IdentityModel.Tokens.Jwt` 6.15.0 reports a known vulnerability (NU1902) and .NET 6 is out of support: plan an upgrade.
- Use ECR image scanning and restrict the IAM roles of the nodes.

## 9. Troubleshooting

- **Pod in CrashLoopBackOff**: `kubectl logs deployment/dotnetcontwithblock -n dotnetcontwithblock` and `kubectl describe pod`. An unset `AppSettings__Secret` makes sign-in fail (the Secret key must exist).
- **ImagePullBackOff**: check the image URI and that the node role can pull from ECR.
- **Pods not ready**: probe `/health` on port 8080; check `kubectl get endpoints -n dotnetcontwithblock`.
- **Service issues**: the Service selects `app: dotnetcontwithblock`; check the labels with `kubectl get pods --show-labels`.
- **Ingress has no address**: confirm the AWS Load Balancer Controller runs (`kubectl get pods -n kube-system`), and read `kubectl describe ingress -n dotnetcontwithblock` and the controller logs.
- **Cluster access denied**: check `aws sts get-caller-identity` and the cluster access entry.

## 10. Scaling and management

```bash
kubectl scale deployment/dotnetcontwithblock -n dotnetcontwithblock --replicas=4
kubectl autoscale deployment dotnetcontwithblock -n dotnetcontwithblock --cpu-percent=70 --min=2 --max=6
kubectl set image deployment/dotnetcontwithblock dotnetcontwithblock=<new image URI> -n dotnetcontwithblock
kubectl rollout history deployment/dotnetcontwithblock -n dotnetcontwithblock
```

Rolling updates are the default Deployment strategy. HPA needs metrics-server. **Important**: the data is an EF Core in-memory database, so each replica holds its own separate data and data is lost on restart. Replace it with a real database (reached through environment variables) before relying on more than one replica.

## 11. .NET notes

- **Kestrel**: listens on `http://+:8080`; HTTPS is terminated at the ALB. Tune limits through `Kestrel__Limits__*` environment variables.
- **Garbage collector**: workstation non-concurrent-server GC (`DOTNET_gcServer=0`) and `DOTNET_GCHeapHardLimitPercent=4B` (hex, 75% of the container memory limit). Raise the memory limit rather than the GC percent if you see OOM kills.
- **Culture and time zone**: `LANG=en_US.UTF-8`, `TZ=UTC`.
- **Monitoring**: add Application Insights or OpenTelemetry/CloudWatch Container Insights; logs go to stdout.
- **Security**: non-root user, HTTPS redirection through the ALB (add `UseHttpsRedirection` and forwarded headers if you terminate TLS elsewhere), security headers (HSTS, `X-Content-Type-Options`) through middleware or the ALB, authorization through the app's `[Authorize]` attribute and JWT middleware, CORS restricted to known origins, and Data Protection keys persisted to shared storage if you use cookies or antiforgery with several replicas.
