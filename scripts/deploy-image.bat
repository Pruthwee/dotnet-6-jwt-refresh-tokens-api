@echo off & setlocal enabledelayedexpansion
rem Deploys the pushed DotnetContWithBlock image to AWS EKS.
rem Run from the repository root with scripts\deploy-image.bat

set "APP_NAME=dotnetcontwithblock"
set "NAMESPACE=dotnetcontwithblock"
set "TMP_OUT=%TEMP%\dotnetcontwithblock-deploy.txt"

echo === Deploy %APP_NAME% to AWS EKS ===

where aws >nul 2>&1
if !ERRORLEVEL! neq 0 (
    echo The AWS CLI is not installed
    exit /b 1
)
where kubectl >nul 2>&1
if !ERRORLEVEL! neq 0 (
    echo kubectl is not installed
    exit /b 1
)

set /p AWS_REGION="Enter the AWS region, for example us-east-1: "
set /p CLUSTER_NAME="Enter the EKS cluster name: "
set /p IMAGE_URI="Enter the image URI, registry/repository and tag as pushed by build-push.bat: "

if "!AWS_REGION!"=="" (
    echo Region, cluster name and image URI are required
    exit /b 1
)
if "!CLUSTER_NAME!"=="" (
    echo Region, cluster name and image URI are required
    exit /b 1
)
if "!IMAGE_URI!"=="" (
    echo Region, cluster name and image URI are required
    exit /b 1
)

set /p APPSETTINGS_REFRESHTOKENTTL="Enter value for APPSETTINGS_REFRESHTOKENTTL, the refresh token lifetime in days (or press Enter to skip): "
if "!APPSETTINGS_REFRESHTOKENTTL!"=="" set "APPSETTINGS_REFRESHTOKENTTL=2"

rem The JWT signing secret is read without echo through PowerShell
powershell -NoProfile -Command "$s = Read-Host 'Enter value for AppSettings__Secret, the JWT signing secret' -AsSecureString; [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($s))" > "!TMP_OUT!"
set /p APPSETTINGS_SECRET=<"!TMP_OUT!"
del "!TMP_OUT!" >nul 2>&1
if "!APPSETTINGS_SECRET!"=="" (
    echo The JWT signing secret is required
    exit /b 1
)

echo Configuring kubectl for cluster !CLUSTER_NAME!
aws eks update-kubeconfig --region !AWS_REGION! --name !CLUSTER_NAME!
if !ERRORLEVEL! neq 0 (
    echo Could not configure kubectl for the cluster
    exit /b 1
)
kubectl cluster-info
if !ERRORLEVEL! neq 0 exit /b 1

echo Applying the namespace
kubectl apply -f kubernetes/namespace.yaml
if !ERRORLEVEL! neq 0 (
    echo Namespace failed
    exit /b 1
)

echo Creating the Secret %APP_NAME%-secrets
kubectl create secret generic %APP_NAME%-secrets -n %NAMESPACE% --from-literal=AppSettings__Secret="!APPSETTINGS_SECRET!" --dry-run=client -o yaml | kubectl apply -f -
if !ERRORLEVEL! neq 0 (
    echo Secret failed
    exit /b 1
)

echo Filling in the placeholders
powershell -NoProfile -Command "(Get-Content kubernetes/deployment.yaml -Raw).Replace('{{IMAGE_URI}}', $env:IMAGE_URI).Replace('{{NAMESPACE}}', $env:NAMESPACE).Replace('{{APPSETTINGS_REFRESHTOKENTTL}}', $env:APPSETTINGS_REFRESHTOKENTTL) | Set-Content -NoNewline kubernetes/deployment.yaml"
if !ERRORLEVEL! neq 0 (
    echo Could not fill in the placeholders
    exit /b 1
)

echo Applying the deployment, service and ingress
kubectl apply -f kubernetes/deployment.yaml
if !ERRORLEVEL! neq 0 (
    echo Deployment failed
    exit /b 1
)
kubectl apply -f kubernetes/service.yaml
if !ERRORLEVEL! neq 0 (
    echo Service failed
    exit /b 1
)
kubectl apply -f kubernetes/ingress.yaml
if !ERRORLEVEL! neq 0 (
    echo Ingress failed
    exit /b 1
)

echo Waiting for the rollout
kubectl rollout status deployment/%APP_NAME% -n %NAMESPACE% --timeout=300s
if !ERRORLEVEL! neq 0 (
    echo The rollout failed. To roll back run
    echo   kubectl rollout undo deployment/%APP_NAME% -n %NAMESPACE%
    echo To inspect run
    echo   kubectl describe pods -n %NAMESPACE%
    echo   kubectl logs deployment/%APP_NAME% -n %NAMESPACE%
    exit /b 1
)

kubectl get pods,svc,ingress -n %NAMESPACE%

kubectl get ingress %APP_NAME%-ingress -n %NAMESPACE% -o jsonpath="{.status.loadBalancer.ingress[0].hostname}" > "!TMP_OUT!" 2>nul
set "INGRESS_HOST="
set /p INGRESS_HOST=<"!TMP_OUT!"
del "!TMP_OUT!" >nul 2>&1
if "!INGRESS_HOST!"=="" (
    echo The load balancer address is not ready yet. Check again with kubectl get ingress -n %NAMESPACE%
) else (
    echo The application address is !INGRESS_HOST! over http, and the health check path is /health
)

echo Rollback if needed with kubectl rollout undo deployment/%APP_NAME% -n %NAMESPACE%
endlocal
