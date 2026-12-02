# dotnet-cont Deployment Guide

## Prerequisites and System Requirements

### Local Development
- [.NET 6.0 SDK](https://dotnet.microsoft.com/download/dotnet/6.0) or later
- Docker Desktop (or Docker Engine)
- Docker Compose

### AWS EKS Deployment
- AWS CLI v2
- kubectl (matching your EKS cluster version)
- eksctl (for cluster creation)
- Docker (for building images)
- IAM permissions for ECR and EKS

### Minimum Requirements
- CPU: 1 core (minimum), 2 cores (recommended)
- Memory: 512 MiB (minimum), 1 GiB (recommended)

## Local Setup with Docker Compose

1. Set the required environment variable for the JWT secret:

   ```bash
   export APPSETTINGS__SECRET="your-secret-key-here"
   ```

2. Build and run with Docker Compose:

   ```bash
   docker-compose up --build
   ```

3. The application will be available at `http://localhost:8080`
4. Health check endpoint: `http://localhost:8080/health`

## Building and Pushing the Container Image

### Option 1: AWS ECR (Recommended for EKS)

```bash
./scripts/build-push.sh
```

When prompted:
1. Select `1` for AWS ECR
2. Enter your AWS region (e.g., `us-east-1`)
3. Enter your AWS account ID
4. Enter the image tag (or press Enter for `latest`)

### Option 2: Docker Hub

```bash
./scripts/build-push.sh
```

When prompted:
1. Select `2` for Docker Hub
2. Enter your Docker Hub username
3. Set `DOCKER_PASSWORD` environment variable before running

### Windows (PowerShell / CMD)

```cmd
scripts\build-push.bat
```

## Deploying to AWS EKS

### EKS Cluster Setup

If you don't have an EKS cluster:

```bash
eksctl create cluster \
  --name dotnet-cont \
  --region us-east-1 \
  --nodegroup-name dotnet-cont-nodes \
  --node-type t3.medium \
  --nodes 2 \
  --nodes-max 4
```

### Configure kubectl

```bash
aws eks update-kubeconfig --region us-east-1 --name dotnet-cont
```

### Deploy

```bash
./scripts/deploy-image.sh
```

When prompted:
1. Enter your AWS region
2. Enter your EKS cluster name
3. Enter the full image URI (from the build-push step)
4. Enter the `AppSettings__Secret` value (for JWT token signing)

### Windows

```cmd
scripts\deploy-image.bat
```

### Verify Deployment

```bash
kubectl get pods -n dotnet-cont
kubectl get svc -n dotnet-cont
kubectl get ingress -n dotnet-cont
```

## Kubernetes Manifests

### Namespace (`kubernetes/namespace.yaml`)
Creates a dedicated namespace `dotnet-cont` for the application.

### Deployment (`kubernetes/deployment.yaml`)
- **Replicas**: 2 (for high availability)
- **Container port**: 8080
- **Image**: Configurable via placeholder `{{IMAGE_URI}}`
- **Environment variables**:
  - `ASPNETCORE_URLS`: `http://+:8080`
  - `ASPNETCORE_ENVIRONMENT`: `Production`
  - `DOTNET_SYSTEM_GLOBALIZATION_INVARIANT`: `false`
  - `DOTNET_GC_SERVER`: `true`
- **Secrets**: `AppSettings__Secret` is sourced from a Kubernetes Secret
- **Resources**:
  - Requests: 250m CPU, 512Mi memory
  - Limits: 500m CPU, 1Gi memory
- **Liveness probe**: HTTP GET `/health` on port 8080
- **Readiness probe**: HTTP GET `/health` on port 8080

### Service (`kubernetes/service.yaml`)
- **Type**: ClusterIP
- **Port**: 80 → 8080 (container port)
- **Selector**: `app: dotnet-cont`

### Ingress (`kubernetes/ingress.yaml`)
- **Ingress class**: ALB (AWS Load Balancer Controller)
- **Scheme**: Internet-facing
- **Host**: `dotnet-cont.example.com`
- **Backend protocol**: HTTP

## Configuration Management

### Environment Variables

| Variable | Description | Default |
|---|---|---|
| `ASPNETCORE_URLS` | Kestrel bind URL | `http://+:8080` |
| `ASPNETCORE_ENVIRONMENT` | .NET environment | `Production` |
| `AppSettings__Secret` | JWT signing secret | (empty - must be set) |
| `AppSettings__RefreshTokenTTL` | Refresh token TTL in days | `2` |
| `DOTNET_SYSTEM_GLOBALIZATION_INVARIANT` | Globalization mode | `false` |
| `DOTNET_GC_SERVER` | Server GC mode | `true` |

### Secrets

The `AppSettings__Secret` is stored in a Kubernetes Secret named `dotnet-cont-secrets`. The deploy script creates it automatically:

```bash
kubectl create secret generic dotnet-cont-secrets \
  -n dotnet-cont \
  --from-literal="AppSettings__Secret=your-secret-value"
```

### Docker Compose

Docker Compose reads the secret from the `APPSETTINGS__SECRET` environment variable:

```bash
export APPSETTINGS__SECRET="your-secret-key-here"
docker-compose up --build
```

## Security Considerations and Best Practices

### Non-Root Container User
The Docker image runs as a non-root user (`appuser`) for improved container security.

### HTTPS Redirection
The application is designed to run behind an ALB that handles TLS termination. The ALB Ingress is configured with `alb.ingress.kubernetes.io/backend-protocol: HTTP`, so the container listens on plain HTTP while the ALB handles HTTPS.

### JWT Authentication
- JWT tokens are signed using the `AppSettings__Secret` value
- The secret must be at least 32 characters long
- Refresh tokens expire after 7 days
- JWT tokens expire after 15 minutes

### CORS
The application has a permissive CORS policy configured. In production, restrict the allowed origins:

```csharp
app.UseCors(x => x
    .WithOrigins("https://your-frontend-domain.com")
    .AllowAnyMethod()
    .AllowAnyHeader()
    .AllowCredentials());
```

### Data Protection
- The application uses an in-memory database by default (suitable for single-instance deployments)
- For multi-instance deployments (replicas > 1), configure a shared data store
- JWT secret must be consistent across all replicas

## .NET Notes

### Runtime Settings

#### Kestrel Configuration
The application uses environment variable-based Kestrel configuration:
- `ASPNETCORE_URLS=http://+:8080` binds Kestrel to all interfaces on port 8080
- No hardcoded URLs in `Program.cs` — the `app.Run()` call uses the default configuration

#### Garbage Collector
- Server GC is enabled (`DOTNET_GC_SERVER=true`) for better throughput in multi-core container environments
- Concurrent GC is enabled (`DOTNET_GC_CONCURRENT=true`) to reduce latency

#### Globalization
- `DOTNET_SYSTEM_GLOBALIZATION_INVARIANT=false` enables full globalization support

### Health Check
The application exposes a health check endpoint at `/health` using ASP.NET Core's built-in health checks:

```csharp
builder.Services.AddHealthChecks();
app.MapHealthChecks("/health");
```

This endpoint is used by Kubernetes liveness and readiness probes.

### Application Insights
No Application Insights integration is configured. To add monitoring, add the `Microsoft.ApplicationInsights.AspNetCore` package and configure the instrumentation key via the `APPLICATIONINSIGHTS_CONNECTION_STRING` environment variable.

### Scaling and Management

#### Horizontal Pod Autoscaler (HPA)
To enable auto-scaling based on CPU utilization:

```yaml
apiVersion: autoscaling/v2
kind: HorizontalPodAutoscaler
metadata:
  name: dotnet-cont-hpa
  namespace: dotnet-cont
spec:
  scaleTargetRef:
    apiVersion: apps/v1
    kind: Deployment
    name: dotnet-cont
  minReplicas: 2
  maxReplicas: 10
  metrics:
  - type: Resource
    resource:
      name: cpu
      target:
        type: Utilization
        averageUtilization: 70
```

Apply with:
```bash
kubectl apply -f kubernetes/hpa.yaml
```

#### Rolling Updates
Kubernetes performs rolling updates by default. To update the image:

```bash
kubectl set image deployment/dotnet-cont dotnet-cont=<new-image-uri> -n dotnet-cont
```

#### Rollback
To rollback to a previous revision:

```bash
kubectl rollout history deployment/dotnet-cont -n dotnet-cont
kubectl rollout undo deployment/dotnet-cont -n dotnet-cont
```

## Troubleshooting

### Pod Failures
```bash
# Check pod status
kubectl describe pod <pod-name> -n dotnet-cont

# Check pod logs
kubectl logs <pod-name> -n dotnet-cont

# Check previous container logs
kubectl logs <pod-name> -n dotnet-cont --previous
```

### Service Issues
```bash
# Verify service endpoints
kubectl get endpoints -n dotnet-cont

# Test service connectivity from within the cluster
kubectl run debug --image=curlimages/curl -it --rm -- sh
curl http://dotnet-cont-service:80/health
```

### Ingress Problems
```bash
# Check ingress status
kubectl describe ingress dotnet-cont-ingress -n dotnet-cont

# Verify ALB was created
kubectl get ingress -n dotnet-cont -o wide
```

### Health Check Failures
```bash
# Test health endpoint directly
kubectl exec -it <pod-name> -n dotnet-cont -- curl http://localhost:8080/health
```
