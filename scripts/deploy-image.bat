@echo off
setlocal enabledelayedexpansion

REM Deploy script for dotnet-cont to AWS EKS
REM Run from the repository root

echo === dotnet-cont Deployment to AWS EKS ===

set "PROJECT_NAME=dotnet-cont"

REM Prompt for cluster details
set /p AWS_REGION="Enter AWS region (e.g., us-east-1): "
set /p CLUSTER_NAME="Enter EKS cluster name: "

REM Prompt for image URI
set /p IMAGE_URI="Enter full image URI (registry/repo:tag): "

REM Prompt for credentials
echo.
echo === Credentials ===
echo These will be stored in a Kubernetes Secret.
echo.

echo The application needs AppSettings__Secret for JWT token signing.
set /p APPSETTINGS_SECRET_VALUE="Enter AppSettings__Secret: "

REM Configure kubectl
echo.
echo === Configuring kubectl for EKS ===
call aws eks update-kubeconfig --region !AWS_REGION! --name !CLUSTER_NAME!
if !ERRORLEVEL! neq 0 (echo kubectl configuration failed & exit /b 1)
kubectl cluster-info
if !ERRORLEVEL! neq 0 exit /b 1
echo kubectl configured successfully.

REM Apply namespace
echo.
echo === Applying namespace ===
kubectl apply -f kubernetes/namespace.yaml
if !ERRORLEVEL! neq 0 (echo Namespace apply failed & exit /b 1)
echo Namespace applied.

REM Create Secret
echo.
echo === Creating Kubernetes Secret ===
kubectl create secret generic !PROJECT_NAME!-secrets ^
    -n !PROJECT_NAME! ^
    --from-literal="AppSettings__Secret=!APPSETTINGS_SECRET_VALUE!" ^
    --dry-run=client -o yaml | kubectl apply -f -
if !ERRORLEVEL! neq 0 (echo Secret creation failed & exit /b 1)
echo Secret created.

REM Replace IMAGE_URI placeholder in deployment.yaml
echo.
echo === Deploying application ===
powershell -Command "(Get-Content kubernetes/deployment.yaml) -replace '{{IMAGE_URI}}', '!IMAGE_URI!' | Set-Content kubernetes/deployment.yaml"
if !ERRORLEVEL! neq 0 (echo Placeholder replacement failed & exit /b 1)

REM Apply deployment, service, and ingress
kubectl apply -f kubernetes/deployment.yaml
if !ERRORLEVEL! neq 0 (echo Deployment apply failed & exit /b 1)
kubectl apply -f kubernetes/service.yaml
if !ERRORLEVEL! neq 0 (echo Service apply failed & exit /b 1)
kubectl apply -f kubernetes/ingress.yaml
if !ERRORLEVEL! neq 0 (echo Ingress apply failed & exit /b 1)

echo.
echo === Waiting for deployment rollout ===
kubectl rollout status deployment/!PROJECT_NAME! -n !PROJECT_NAME!
if !ERRORLEVEL! neq 0 (echo Rollout failed & exit /b 1)

echo.
echo === Deployment Status ===
kubectl get pods,svc,ingress -n !PROJECT_NAME!

echo.
echo === Application URL ===
echo Once the ALB is provisioned, the application will be available at:
echo http://dotnet-cont.example.com

echo.
echo === Deployment Complete ===
echo To rollback: kubectl rollout undo deployment/!PROJECT_NAME! -n !PROJECT_NAME!

endlocal
