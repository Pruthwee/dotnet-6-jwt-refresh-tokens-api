# Deployment Guide: Dotnet-ContBlockers on AWS EKS

Dotnet-ContBlockers is an ASP.NET Core 6 Web API (JWT authentication with refresh tokens, EF Core InMemory database). It listens on port **8080** in the container and exposes a health endpoint at **`/health`**.

## 1. Prerequisites and system requirements

- Docker 20.10+ (to build and push the image)
- AWS CLI v2, configured with `aws configure` or SSO
- kubectl matching your cluster version (within one minor version)
- eksctl (to create the cluster)
- IAM permissions: `ecr:*` on the repository (create, login, push), `eks:DescribeCluster`, and a mapping of your IAM identity into the cluster (aws-auth ConfigMap or EKS access entries)
- The AWS Load Balancer Controller installed in the cluster (the ingress uses the `alb` class)
- Resources per pod: request 250m CPU / 512Mi memory, limit 500m CPU / 1Gi memory; 2 replicas
- The application has no `.sln` or `global.json`: the single project is `WebApi.csproj` (`net6.0`)

## 2. Local setup with Docker Compose

`docker-compose.yml` runs only the application. The JWT secret is never stored in a file: export it in the shell that runs compose.

```bash
export AppSettings__Secret='a-long-random-secret'
docker compose up --build
curl http://localhost:8080/health
```

Optional: `AppSettings__RefreshTokenTTL` (days, default 2). Compose mounts `./appsettings.json` read-only and a `app-logs` volume at `/app/logs`.

## 3. Build and push the image

From the repository root:

- Linux / macOS: `./scripts/build-push.sh`
- Windows: `scripts\build-push.bat`

The script asks for the registry (1. AWS ECR, 2. Docker Hub), then its details, then `IMAGE_TAG` (empty means `latest`). For ECR it logs in with `aws ecr get-login-password`, creates the repository when it is missing and pushes. It builds with `docker build -f Dockerfile -t <registry>/<repo>:<tag> .`. The full image URI it prints is what `deploy-image` asks for.

## 4. Deploy to AWS EKS

### 4.1 Cluster setup and kubectl configuration

```bash
eksctl create cluster --name my-cluster --region us-east-1 --nodes 2
aws eks update-kubeconfig --region us-east-1 --name my-cluster
kubectl cluster-info
```

Install the AWS Load Balancer Controller (Helm chart `eks/aws-load-balancer-controller`) with its IAM role, as described in the AWS documentation.

### 4.2 Run the deployment script

- Linux / macOS: `./scripts/deploy-image.sh`
- Windows: `scripts\deploy-image.bat`

It asks for the AWS region, the cluster name, the image URI, `AppSettings__RefreshTokenTTL` and, without echo, `AppSettings__Secret`. It then configures kubectl (`aws eks update-kubeconfig`), checks `kubectl cluster-info`, applies the namespace, creates the Secret `dotnet-contblockers-secrets` (`kubectl create secret generic ... --dry-run=client -o yaml | kubectl apply -f -`), fills the `{{...}}` placeholders of `deployment.yaml` (the file is restored afterwards), applies the deployment, service and ingress in that order, waits for `kubectl rollout status deployment/dotnet-contblockers -n dotnet-contblockers` and prints pods, services, ingress and the application URL.

### 4.3 The manifests

| File | Content |
| --- | --- |
| `kubernetes/namespace.yaml` | Namespace `dotnet-contblockers` with the label `name: dotnet-contblockers` |
| `kubernetes/deployment.yaml` | Deployment `dotnet-contblockers`, 2 replicas, image `"{{IMAGE_URI}}"`, port 8080, environment (`ASPNETCORE_ENVIRONMENT`, `ASPNETCORE_URLS`, `AppSettings__RefreshTokenTTL`, and `AppSettings__Secret` from the Secret), resources, liveness and readiness probes on `/health` |
| `kubernetes/service.yaml` | Service `dotnet-contblockers-service`, ClusterIP, port 80 to 8080 |
| `kubernetes/ingress.yaml` | Ingress `dotnet-contblockers-ingress`, ALB annotations (`kubernetes.io/ingress.class: alb`, `alb.ingress.kubernetes.io/scheme: internet-facing`), host `dotnet-contblockers.example.com`, path `/` to the service on port 80 |

Change the host in `ingress.yaml` to your own domain before deploying.

### 4.4 Rollback

```bash
kubectl rollout undo deployment/dotnet-contblockers -n dotnet-contblockers
```

## 5. Configuration management and environment variables

| Variable | Purpose | Source |
| --- | --- | --- |
| `ASPNETCORE_ENVIRONMENT` | `Production` | Dockerfile, compose, deployment |
| `ASPNETCORE_URLS` | `http://+:8080`: the port is no longer hard-coded in `Program.cs` (`app.Run()` reads it) | Dockerfile, compose, deployment |
| `AppSettings__Secret` | JWT signing secret (`AppSettings:Secret`), empty in `appsettings.json` | Kubernetes Secret `dotnet-contblockers-secrets`, key `AppSettings__Secret` |
| `AppSettings__RefreshTokenTTL` | refresh token lifetime in days | deployment placeholder |

The application fails to sign tokens when `AppSettings__Secret` is empty, so always set it. Without `ASPNETCORE_URLS`, Kestrel listens on its default (port 5000) outside the container.

## 6. Health check endpoint

The application had none. `/health` was added (`AddHealthChecks()` and `MapHealthChecks("/health")` in `Program.cs`). It answers `Healthy` with HTTP 200 as long as the process runs, and the liveness and readiness probes and the ALB health check use it.

## 7. Security considerations and best practices

- Never put the JWT secret in a file, image or manifest; it comes from the Secret. Rotate it by updating the Secret and restarting the pods (existing tokens become invalid).
- The container runs as the non-root user 10001 and there is no package manager or health tool in the runtime image.
- Use AWS Secrets Manager with the Secrets Store CSI driver, or sealed secrets, for stronger secret handling.
- Terminate TLS at the ALB (add an ACM certificate annotation `alb.ingress.kubernetes.io/certificate-arn` and `listen-ports`); the pod listens on plain HTTP.
- The application starts with a hard-coded test user (`test` / `test`) and a permissive CORS policy (any origin with credentials). Remove or restrict both before production use.
- The database is EF Core InMemory: data is lost on restart and is not shared between the 2 replicas, so users, refresh tokens and the test user exist per pod. Move to a real database (configured via environment variables) before relying on it.
- `System.IdentityModel.Tokens.Jwt` 6.15.0 and the net6.0 target are out of support or flagged by the SDK (NU1902, NETSDK1138).

## 8. .NET notes

- **Runtime image**: the job's base image is `mcr.microsoft.com/dotnet/runtime:6.0`, which has no ASP.NET Core shared framework. The build stage therefore publishes self-contained for linux-x64 (`dotnet publish -c Release -r linux-x64 --self-contained true -o /app/publish`), and the container starts the `/app/WebApi` executable.
- **Kestrel**: listens on `ASPNETCORE_URLS` (`http://+:8080`). Tune limits via `Kestrel__Limits__MaxConcurrentConnections` etc.
- **Garbage collector**: workstation non-concurrent-server mode (`DOTNET_gcServer=0`) and `DOTNET_GCHeapHardLimitPercent=4B` (hex, 75 %) of the container memory limit. Use server GC only with larger CPU limits.
- **Culture and time zone**: `LANG=C.UTF-8`, `TZ=UTC`.
- **Monitoring**: the application has no Application Insights or Serilog; add the packages and set their connection strings through environment variables if needed. Logs go to the console, readable with `kubectl logs`.
- **Security**: HTTPS redirection is not used (TLS ends at the ALB). Authentication is a custom JWT middleware; add security headers (HSTS at the ALB, `X-Content-Type-Options`) and restrict CORS and data protection keys (not used by this API) as needed.
- **Graceful shutdown**: the entry point is in exec form, so the application is PID 1 and handles SIGTERM.

## 9. Troubleshooting

- **Pod failures**: `kubectl get pods -n dotnet-contblockers`, `kubectl describe pod <pod> -n dotnet-contblockers`, `kubectl logs <pod> -n dotnet-contblockers`. `ImagePullBackOff`: check the image URI and that the node role can read ECR. `CrashLoopBackOff`: read the logs. `CreateContainerConfigError`: the Secret `dotnet-contblockers-secrets` is missing.
- **Probe failures**: `kubectl port-forward deploy/dotnet-contblockers 8080:8080` and `curl localhost:8080/health`.
- **Service issues**: `kubectl get endpoints dotnet-contblockers-service -n dotnet-contblockers` must list pod IPs; the selector is `app: dotnet-contblockers`.
- **Ingress problems**: `kubectl describe ingress dotnet-contblockers-ingress -n dotnet-contblockers`; check that the AWS Load Balancer Controller runs in `kube-system` (`kubectl logs -n kube-system deployment/aws-load-balancer-controller`), that subnets carry the tags `kubernetes.io/role/elb`, and that DNS for the host points at the ALB.
- **EKS access errors**: `aws sts get-caller-identity`, then `aws eks update-kubeconfig` again; check the aws-auth ConfigMap or access entries.

## 10. Scaling and management

- Manual scaling: `kubectl scale deployment/dotnet-contblockers --replicas=4 -n dotnet-contblockers` (note that the in-memory database is per pod).
- HPA: `kubectl autoscale deployment dotnet-contblockers --cpu-percent=70 --min=2 --max=6 -n dotnet-contblockers` (needs metrics-server).
- Node scaling: Cluster Autoscaler or Karpenter, or `eksctl scale nodegroup`.
- Rolling updates: run `build-push` with a new tag, then `deploy-image`; or `kubectl set image deployment/dotnet-contblockers dotnet-contblockers=<new image> -n dotnet-contblockers`; follow with `kubectl rollout status`.
- Rollbacks: `kubectl rollout history deployment/dotnet-contblockers -n dotnet-contblockers` and `kubectl rollout undo`.
