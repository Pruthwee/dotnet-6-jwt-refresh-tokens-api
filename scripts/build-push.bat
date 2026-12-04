@echo off
setlocal enabledelayedexpansion
rem Build the Docker image and push it to AWS ECR or Docker Hub.
rem Run from the repository root: scripts\build-push.bat

set "PROJECT_NAME=Dotnet-ContBlockers"
set "TMPFILE=%TEMP%\build-push-%RANDOM%.txt"

powershell -NoProfile -Command "('!PROJECT_NAME!'.ToLower() -replace '[^a-z0-9]+','-').Trim('-')" > "!TMPFILE!"
set /p IMAGE_NAME=<"!TMPFILE!"

where docker >nul 2>&1
if !ERRORLEVEL! neq 0 (
    echo Error - docker is required but not installed
    exit /b 1
)

echo Select the registry
echo   1. AWS ECR
echo   2. Docker Hub
set /p REGISTRY_CHOICE="Enter your choice (1 or 2): "

if "!REGISTRY_CHOICE!"=="1" (
    where aws >nul 2>&1
    if !ERRORLEVEL! neq 0 (
        echo Error - the AWS CLI is required but not installed
        exit /b 1
    )
    set /p AWS_REGION="Enter the AWS region (for example us-east-1): "
    set /p AWS_ACCOUNT_ID="Enter the AWS account ID: "
    set "ECR_REPO="
    set /p ECR_REPO="Enter the ECR repository name (Enter for !IMAGE_NAME!): "
    if "!ECR_REPO!"=="" set "ECR_REPO=!IMAGE_NAME!"
    powershell -NoProfile -Command "(('!ECR_REPO!'.ToLower() -replace '[^a-z0-9/_.-]+','-').Trim('-'))" > "!TMPFILE!"
    set /p ECR_REPO=<"!TMPFILE!"
    set "REGISTRY_URL=!AWS_ACCOUNT_ID!.dkr.ecr.!AWS_REGION!.amazonaws.com"
) else if "!REGISTRY_CHOICE!"=="2" (
    set /p DOCKER_USERNAME="Enter your Docker Hub username: "
    set /p DOCKER_PASSWORD="Enter your Docker Hub password or access token: "
    powershell -NoProfile -Command "('!DOCKER_USERNAME!'.ToLower())" > "!TMPFILE!"
    set /p DOCKER_USERNAME=<"!TMPFILE!"
) else (
    echo Invalid choice. Enter 1 or 2
    del "!TMPFILE!" >nul 2>&1
    exit /b 1
)

set "IMAGE_TAG="
set /p IMAGE_TAG="Enter IMAGE_TAG (Enter for latest): "
if "!IMAGE_TAG!"=="" set "IMAGE_TAG=latest"
powershell -NoProfile -Command "(('!IMAGE_TAG!' -replace '[^A-Za-z0-9_.-]+','-').Trim('-'))" > "!TMPFILE!"
set /p IMAGE_TAG=<"!TMPFILE!"
if "!IMAGE_TAG!"=="" set "IMAGE_TAG=latest"
del "!TMPFILE!" >nul 2>&1

if "!REGISTRY_CHOICE!"=="1" (
    set "FULL_IMAGE_NAME=!REGISTRY_URL!/!ECR_REPO!:!IMAGE_TAG!"
) else (
    set "FULL_IMAGE_NAME=!DOCKER_USERNAME!/!IMAGE_NAME!:!IMAGE_TAG!"
)

echo Building image !FULL_IMAGE_NAME!
docker build -f Dockerfile -t !FULL_IMAGE_NAME! .
if !ERRORLEVEL! neq 0 (
    echo Docker build failed
    exit /b 1
)
echo Build finished

if "!REGISTRY_CHOICE!"=="1" (
    echo Logging in to AWS ECR
    aws ecr get-login-password --region !AWS_REGION! | docker login --username AWS --password-stdin !REGISTRY_URL!
    if !ERRORLEVEL! neq 0 (
        echo ECR login failed
        exit /b 1
    )
    echo Checking the ECR repository
    aws ecr describe-repositories --repository-names !ECR_REPO! --region !AWS_REGION! >nul 2>&1
    if !ERRORLEVEL! neq 0 (
        echo Creating ECR repository...
        aws ecr create-repository --repository-name !ECR_REPO! --region !AWS_REGION!
        if !ERRORLEVEL! neq 0 (
            echo ECR repository creation failed
            exit /b 1
        )
    )
) else (
    echo Logging in to Docker Hub
    echo !DOCKER_PASSWORD! | docker login --username !DOCKER_USERNAME! --password-stdin
    if !ERRORLEVEL! neq 0 (
        echo Docker Hub login failed
        exit /b 1
    )
)

echo Pushing !FULL_IMAGE_NAME!
docker push !FULL_IMAGE_NAME!
if !ERRORLEVEL! neq 0 (
    echo Docker push failed
    exit /b 1
)

echo Done. Image pushed !FULL_IMAGE_NAME!
echo Use this image URI with scripts\deploy-image.bat
endlocal
