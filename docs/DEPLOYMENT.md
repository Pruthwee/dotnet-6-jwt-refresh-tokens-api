# DotnetBlocker - Deployment Guide

## Prerequisites

### System Requirements
- .NET 6.0 SDK (for local builds)
- Docker 20.10+
- AWS CLI 2.x
- kubectl 1.21+
- eksctl (optional, for cluster creation)

### AWS Permissions
The deploying IAM user/role must have:
- `ecr:*` (for ECR repository management and image push)
- `eks:DescribeCluster` and `eks:ListClusters` (for kubeconfig)
- `eks:AccessKubernetesCluster` (for kubectl operations)
- Kubernetes RBAC: `admin` or equivalent on the target namespace

## Local Setup with Docker Compose

```bash
# Set the JWT signing secret
export APPSETTINGS__SECRET="your-secret-key-here"

# Build and run locally
docker-compose up --build
```

The application will be available at `http://localhost:8080`.
The health check endpoint is at `http://localhost:8080/health`.

### Environment Variables
| Variable | Description | Default |
|---|---|---|
| `ASPNETCORE_ENVIRONMENT` | .NET environment | `Production` |
| `ASPNETCORE_URLS` | Kestrel listen URL | `http://+:8080` |
| `AppSettings__Secret` | JWT signing secret | (required) |
| `AppSettings__RefreshTokenTTL` | Refresh token TTL in days | `2` |

## Building and Pushing to AWS ECR

### Using the shell script (Linux/macOS):
```bash
./scripts/build-push.sh
```

You will be prompted for:
1. AWS region
2. ECR repository name (default: `dotnetblocker`)
3. Image tag (default: `latest`)

### Using the batch script (Windows):
```cmd
scripts\build-push.bat
```

### Manual build:
```bash
aws ecr get-login-password --region us-east-1 | docker login --username AWS --password-stdin <account>.dkr.ecr.us-east-1.amazonaws.com
docker build -f Dockerfile -t <account>.dkr.ecr.us-east-1.amazonaws.com/dotnetblocker:latest .
docker push <account>.dkr.ecr.us-east-1.amazonaws.com/dotnetblocker:latest
```

## Deploying to AWS EKS

### Using the shell script (Linux/macOS):
```bash
./scripts/deploy-image.sh
```

You will be prompted for:
1. AWS region (e.g., `us-east-1`)
2. EKS cluster name
3. Full image URI (e.g., `<account>.dkr.ecr.us-east-1.amazonaws.com/dotnetblocker:latest`)
4. AppSettings__Secret (entered without echo for security)

### Using the batch script (Windows):
```cmd
scripts\deploy-image.bat
```

### Manual deployment:
```bash
# Configure kubectl
aws eks update-kubeconfig --region us-east-1 --name my-cluster

# Create namespace
kubectl apply -f kubernetes/namespace.yaml

# Create secret for JWT signing key
kubectl create secret generic dotnetblocker-secrets \
    -n dotnetblocker \
    --from-literal=appsettings-secret="your-secret-key" \
    --dry-run=client -o yaml | kubectl apply -f -

# Deploy application
kubectl apply -f kubernetes/deployment.yaml
kubectl apply -f kubernetes/service.yaml
kubectl apply -f kubernetes/ingress.yaml

# Wait for rollout
kubectl rollout status deployment/dotnetblocker -n dotnetblocker
```

## Kubernetes Manifests

### Namespace (`kubernetes/namespace.yaml`)
Creates the `dotnetblocker` namespace for resource isolation.

### Deployment (`kubernetes/deployment.yaml`)
- 2 replicas for high availability
- Container port 8080 (HTTP)
- Liveness and readiness probes on `/health`
- Resource requests: 250m CPU, 512Mi memory
- Resource limits: 500m CPU, 1Gi memory
- Environment variables for configuration
- JWT secret from Kubernetes Secret

### Service (`kubernetes/service.yaml`)
- ClusterIP service exposing port 80 to container port 8080
- Routes traffic to pods with label `app: dotnetblocker`

### Ingress (`kubernetes/ingress.yaml`)
- AWS ALB Ingress Controller (`kubernetes.io/ingress.class: alb`)
- Internet-facing scheme
- HTTP backend protocol
- Host: `dotnetblocker.example.com`
- Path: `/` (prefix) to service on port 80

### Kubernetes Secret
The JWT signing secret (`AppSettings__Secret`) is stored in a Kubernetes Secret named `dotnetblocker-secrets`. It is never hardcoded in the deployment manifest.

## Configuration Management

All configuration is externalized via environment variables:
- The application reads `AppSettings:Secret` from the `AppSettings__Secret` environment variable
- The Kestrel port is set via `ASPNETCORE_URLS`
- The environment is set via `ASPNETCORE_ENVIRONMENT`

In Kubernetes, credentials come from Secrets and non-sensitive config can use ConfigMaps or direct env values.

## Security Considerations

### Container Security
- Runs as non-root user (`appuser`)
- No package managers installed in the runtime image
- No shell tools (curl, wget) in the runtime image
- Multi-stage build minimizes attack surface

### .NET Security
- **HTTPS**: TLS termination is handled by the AWS ALB Ingress. The container listens on plain HTTP (port 8080).
- **Authentication**: JWT-based authentication via `JwtMiddleware`
- **Authorization**: Role-based via `[Authorize]` attribute on controllers
- **CORS**: Configured with permissive origin policy (suitable for API consumption; tighten in production)
- **Data Protection**: JWT tokens expire after 15 minutes; refresh tokens after 7 days
- **Secrets**: JWT signing secret is externalized to environment variables and Kubernetes Secrets

### .NET Runtime Settings
- `DOTNET_RUNNING_IN_CONTAINER=true` enables container-aware GC behavior
- `DOTNET_SYSTEM_GLOBALIZATION_INVARIANT=false` ensures full globalization support

## .NET Notes

### Runtime
- Built on .NET 6.0 with the `mcr.microsoft.com/dotnet/runtime:6.0` base image
- ASP.NET Core Web API with framework-dependent deployment
- Self-contained publishing is not needed since the runtime image includes the ASP.NET Core shared framework

### Kestrel Configuration
- Listens on `http://+:8080` via the `ASPNETCORE_URLS` environment variable
- No hardcoded ports in code (removed from `Program.cs`)
- Container runs as non-root user on port 8080

### Health Check
- Endpoint: `GET /health`
- Returns 200 OK with health status
- Used by Kubernetes liveness and readiness probes

### Database
- Uses EF Core InMemory database for development/testing
- For production, replace with a real database (e.g., PostgreSQL, SQL Server) via connection string configuration

### Troubleshooting

#### Pod failures
```bash
kubectl describe pod <pod-name> -n dotnetblocker
kubectl logs <pod-name> -n dotnetblocker
```

#### Service issues
```bash
kubectl get svc -n dotnetblocker
kubectl describe svc dotnetblocker-service -n dotnetblocker
```

#### Ingress problems
```bash
kubectl get ingress -n dotnetblocker
kubectl describe ingress dotnetblocker-ingress -n dotnetblocker
```
Ensure the AWS Load Balancer Controller is installed and the ALB has time to provision.

#### Rollback
```bash
kubectl rollout undo deployment/dotnetblocker -n dotnetblocker
```

### Scaling
```bash
# Scale replicas
kubectl scale deployment/dotnetblocker --replicas=3 -n dotnetblocker

# Horizontal Pod Autoscaler
kubectl autoscale deployment/dotnetblocker --cpu-percent=70 --min=2 --max=10 -n dotnetblocker
```

### Rolling Updates
```bash
# Update image
kubectl set image deployment/dotnetblocker dotnetblocker=<new-image> -n dotnetblocker

# Monitor rollout
kubectl rollout status deployment/dotnetblocker -n dotnetblocker

# Pause/resume rollout
kubectl rollout pause deployment/dotnetblocker -n dotnetblocker
kubectl rollout resume deployment/dotnetblocker -n dotnetblocker
```
