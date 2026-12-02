@echo off
setlocal enabledelayedexpansion

REM Build and push script for dotnet-cont to AWS ECR or Docker Hub
REM Run from the repository root

echo === dotnet-cont Build and Push ===

set "PROJECT_NAME=dotnet-cont"

echo.
echo Select target platform:
echo 1) AWS ECR
echo 2) Docker Hub
set /p PLATFORM_CHOICE="Enter choice (1 or 2): "

if "!PLATFORM_CHOICE!"=="1" (
    set /p AWS_REGION="Enter AWS region (e.g., us-east-1): "
    set /p AWS_ACCOUNT_ID="Enter AWS account ID: "

    set "REGISTRY_URL=!AWS_ACCOUNT_ID!.dkr.ecr.!AWS_REGION!.amazonaws.com"
    set "ECR_REPO=!PROJECT_NAME!"
    set "FULL_REGISTRY=!REGISTRY_URL!/!ECR_REPO!"
) else if "!PLATFORM_CHOICE!"=="2" (
    set /p DOCKER_USERNAME="Enter Docker Hub username: "
    set "FULL_REGISTRY=!DOCKER_USERNAME!/!PROJECT_NAME!"
) else (
    echo Invalid choice.
    exit /b 1
)

set /p IMAGE_TAG="Enter image tag (press Enter for 'latest'): "
if "!IMAGE_TAG!"=="" set "IMAGE_TAG=latest"

REM Sanitize image name
set "IMAGE_NAME=!PROJECT_NAME!"

echo.
echo === Build Configuration ===
echo Project: !IMAGE_NAME!
echo Tag: !IMAGE_TAG!
echo Full image name: !FULL_REGISTRY!:!IMAGE_TAG!
echo.

REM Login
if "!PLATFORM_CHOICE!"=="1" (
    echo === Logging in to AWS ECR ===
    call aws ecr get-login-password --region !AWS_REGION! | docker login --username AWS --password-stdin !REGISTRY_URL!
    if !ERRORLEVEL! neq 0 (echo ECR login failed & exit /b 1)
    echo ECR login successful.

    REM Create repository if it doesn't exist
    call aws ecr describe-repositories --repository-names !ECR_REPO! --region !AWS_REGION! >nul 2>&1
    if !ERRORLEVEL! neq 0 (
        echo Creating ECR repository: !ECR_REPO!
        call aws ecr create-repository --repository-name !ECR_REPO! --region !AWS_REGION!
    )
) else (
    echo === Logging in to Docker Hub ===
    echo !DOCKER_PASSWORD! | docker login --username !DOCKER_USERNAME! --password-stdin
    if !ERRORLEVEL! neq 0 (echo Docker Hub login failed & exit /b 1)
    echo Docker Hub login successful.
)

REM Build
echo.
echo === Building Docker image ===
docker build -f Dockerfile -t !FULL_REGISTRY!:!IMAGE_TAG! .
if !ERRORLEVEL! neq 0 (echo Docker build failed & exit /b 1)
echo Build successful.

REM Push
echo.
echo === Pushing Docker image ===
docker push !FULL_REGISTRY!:!IMAGE_TAG!
if !ERRORLEVEL! neq 0 (echo Docker push failed & exit /b 1)
echo Push successful.

echo.
echo === Done ===
echo Image: !FULL_REGISTRY!:!IMAGE_TAG!

endlocal
