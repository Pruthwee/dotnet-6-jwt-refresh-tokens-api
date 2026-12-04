@echo off
setlocal enabledelayedexpansion
rem Deploy the pushed image to AWS EKS with kubectl.
rem Run from the repository root: scripts\deploy-image.bat

set "APP_NAME=dotnet-contblockers"
set "NAMESPACE=dotnet-contblockers"
set "WORKFILE=%TEMP%\deploy-image-%RANDOM%.txt"
set "ORIGINAL_DEPLOYMENT=%TEMP%\deployment-original-%RANDOM%.yaml"

where aws >nul 2>&1
if !ERRORLEVEL! neq 0 (
    echo Error - the AWS CLI is required but not installed
    exit /b 1
)
where kubectl >nul 2>&1
if !ERRORLEVEL! neq 0 (
    echo Error - kubectl is required but not installed
    exit /b 1
)

set /p AWS_REGION="Enter the AWS region (for example us-east-1): "
set /p CLUSTER_NAME="Enter the EKS cluster name: "
set /p IMAGE_URI="Enter the image URI (registry/repository and tag): "

if "!AWS_REGION!"=="" (
    echo Error - the region, the cluster name and the image URI are required
    exit /b 1
)
if "!CLUSTER_NAME!"=="" (
    echo Error - the region, the cluster name and the image URI are required
    exit /b 1
)
if "!IMAGE_URI!"=="" (
    echo Error - the region, the cluster name and the image URI are required
    exit /b 1
)

set "APPSETTINGS__REFRESHTOKENTTL="
set /p APPSETTINGS__REFRESHTOKENTTL="Enter value for AppSettings__RefreshTokenTTL in days (or press Enter to skip, default 2): "
if "!APPSETTINGS__REFRESHTOKENTTL!"=="" set "APPSETTINGS__REFRESHTOKENTTL=2"

rem The secret is read without echo through PowerShell
powershell -NoProfile -Command "$s = Read-Host 'Enter value for AppSettings__Secret, the JWT signing secret' -AsSecureString; [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($s))" > "!WORKFILE!"
set "JWT_SECRET="
set /p JWT_SECRET=<"!WORKFILE!"
del "!WORKFILE!" >nul 2>&1
if "!JWT_SECRET!"=="" (
    echo Error - AppSettings__Secret is required
    exit /b 1
)

echo Configuring kubectl for the cluster !CLUSTER_NAME! in !AWS_REGION!
aws eks update-kubeconfig --region !AWS_REGION! --name !CLUSTER_NAME!
if !ERRORLEVEL! neq 0 (
    echo Error - could not configure kubectl for the EKS cluster
    exit /b 1
)
kubectl cluster-info
if !ERRORLEVEL! neq 0 (
    echo Error - the cluster is not reachable
    exit /b 1
)

rem Keep the manifest with its placeholders: it is restored at the end
copy /y kubernetes\deployment.yaml "!ORIGINAL_DEPLOYMENT!" >nul

echo Applying the namespace
kubectl apply -f kubernetes/namespace.yaml
if !ERRORLEVEL! neq 0 (
    echo Error - the namespace could not be applied
    exit /b 1
)

echo Creating the Secret !APP_NAME!-secrets
kubectl create secret generic !APP_NAME!-secrets -n !NAMESPACE! --from-literal=AppSettings__Secret="!JWT_SECRET!" --dry-run=client -o yaml > "!WORKFILE!"
if !ERRORLEVEL! neq 0 (
    del "!WORKFILE!" >nul 2>&1
    echo Error - the Secret could not be created
    exit /b 1
)
kubectl apply -f "!WORKFILE!"
set "SECRET_STATUS=!ERRORLEVEL!"
del "!WORKFILE!" >nul 2>&1
if !SECRET_STATUS! neq 0 (
    echo Error - the Secret could not be applied
    exit /b 1
)

echo Filling in the placeholders
powershell -NoProfile -Command "(Get-Content -Raw 'kubernetes/deployment.yaml').Replace('{{IMAGE_URI}}', $env:IMAGE_URI).Replace('{{NAMESPACE}}', $env:NAMESPACE).Replace('{{APPSETTINGS__REFRESHTOKENTTL}}', $env:APPSETTINGS__REFRESHTOKENTTL) | Set-Content -NoNewline 'kubernetes/deployment.yaml'"
if !ERRORLEVEL! neq 0 (
    echo Error - the placeholders could not be replaced
    copy /y "!ORIGINAL_DEPLOYMENT!" kubernetes\deployment.yaml >nul
    exit /b 1
)

echo Applying the deployment, the service and the ingress
kubectl apply -f kubernetes/deployment.yaml
set "APPLY_STATUS=!ERRORLEVEL!"
copy /y "!ORIGINAL_DEPLOYMENT!" kubernetes\deployment.yaml >nul
del "!ORIGINAL_DEPLOYMENT!" >nul 2>&1
if !APPLY_STATUS! neq 0 (
    echo Error - deployment.yaml could not be applied
    exit /b 1
)
kubectl apply -f kubernetes/service.yaml
if !ERRORLEVEL! neq 0 (
    echo Error - service.yaml could not be applied
    exit /b 1
)
kubectl apply -f kubernetes/ingress.yaml
if !ERRORLEVEL! neq 0 (
    echo Error - ingress.yaml could not be applied
    exit /b 1
)

echo Waiting for the rollout
kubectl rollout status deployment/!APP_NAME! -n !NAMESPACE! --timeout=300s
if !ERRORLEVEL! neq 0 (
    echo Error - the rollout failed. To go back to the previous version run
    echo   kubectl rollout undo deployment/!APP_NAME! -n !NAMESPACE!
    echo To investigate run kubectl describe pods -n !NAMESPACE!
    exit /b 1
)

kubectl get pods,svc,ingress -n !NAMESPACE!

kubectl get ingress !APP_NAME!-ingress -n !NAMESPACE! -o jsonpath="{.status.loadBalancer.ingress[0].hostname}" > "!WORKFILE!" 2>nul
set "INGRESS_HOST="
set /p INGRESS_HOST=<"!WORKFILE!"
del "!WORKFILE!" >nul 2>&1
if not "!INGRESS_HOST!"=="" (
    echo Application URL is !INGRESS_HOST! over http
) else (
    echo The load balancer address is not ready yet. Check later with kubectl get ingress -n !NAMESPACE!
)
echo Health endpoint /health
echo Rollback if needed kubectl rollout undo deployment/!APP_NAME! -n !NAMESPACE!
endlocal
