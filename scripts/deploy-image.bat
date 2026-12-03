@echo off
setlocal enabledelayedexpansion

echo === DotnetBlocker Deploy to AWS EKS ===

set /p AWS_REGION="Enter AWS region (e.g., us-east-1): "
if "!AWS_REGION!"=="" (
    echo Error: AWS region is required
    exit /b 1
)

set /p CLUSTER_NAME="Enter EKS cluster name: "
if "!CLUSTER_NAME!"=="" (
    echo Error: EKS cluster name is required
    exit /b 1
)

set /p IMAGE_URI="Enter full image URI (registry/repo:tag): "
if "!IMAGE_URI!"=="" (
    echo Error: Image URI is required
    exit /b 1
)

set NAMESPACE=dotnetblocker

set /p APPSETTINGS_SECRET="Enter AppSettings__Secret (JWT signing secret): "
if "!APPSETTINGS_SECRET!"=="" (
    echo Error: AppSettings__Secret is required
    exit /b 1
)

echo Configuring kubectl for EKS cluster...
aws eks update-kubeconfig --region !AWS_REGION! --name !CLUSTER_NAME!
if !ERRORLEVEL! neq 0 (
    echo Failed to configure kubectl
    exit /b 1
)

echo Checking cluster connectivity...
kubectl cluster-info
if !ERRORLEVEL! neq 0 (
    echo Failed to connect to cluster
    exit /b 1
)

echo Applying namespace...
kubectl apply -f kubernetes/namespace.yaml
if !ERRORLEVEL! neq 0 (
    echo Failed to apply namespace
    exit /b 1
)

echo Creating Kubernetes Secret for credentials...
kubectl create secret generic !NAMESPACE!-secrets ^
    -n !NAMESPACE! ^
    --from-literal=appsettings-secret="!APPSETTINGS_SECRET!" ^
    --dry-run=client -o yaml | kubectl apply -f -
if !ERRORLEVEL! neq 0 (
    echo Failed to create secret
    exit /b 1
)

echo Replacing placeholders in deployment.yaml...
copy /Y kubernetes\deployment.yaml kubernetes\deployment.yaml.bak >nul
powershell -Command "(Get-Content kubernetes\deployment.yaml) -replace '{{IMAGE_URI}}', '!IMAGE_URI!' | Set-Content kubernetes\deployment.yaml"
powershell -Command "(Get-Content kubernetes\deployment.yaml) -replace '{{NAMESPACE}}', '!NAMESPACE!' | Set-Content kubernetes\deployment.yaml"
del /Q kubernetes\deployment.yaml.bak >nul 2>&1

echo Applying deployment...
kubectl apply -f kubernetes\deployment.yaml
if !ERRORLEVEL! neq 0 (
    echo Failed to apply deployment
    exit /b 1
)

echo Applying service...
kubectl apply -f kubernetes\service.yaml
if !ERRORLEVEL! neq 0 (
    echo Failed to apply service
    exit /b 1
)

echo Applying ingress...
kubectl apply -f kubernetes\ingress.yaml
if !ERRORLEVEL! neq 0 (
    echo Failed to apply ingress
    exit /b 1
)

echo Waiting for deployment rollout...
kubectl rollout status deployment/!NAMESPACE! -n !NAMESPACE!
if !ERRORLEVEL! neq 0 (
    echo Deployment rollout failed
    exit /b 1
)

echo === Deployment complete ===
echo Pods:
kubectl get pods -n !NAMESPACE!
echo.
echo Services:
kubectl get svc -n !NAMESPACE!
echo.
echo Ingress:
kubectl get ingress -n !NAMESPACE!
echo.
echo Application URL: http://dotnetblocker.example.com
echo.
echo To rollback on failure:
echo   kubectl rollout undo deployment/!NAMESPACE! -n !NAMESPACE!

endlocal
