#!/bin/bash
set -e

# Build and push script for dotnet-cont to AWS ECR
# Run from the repository root

echo "=== dotnet-cont Build and Push to AWS ECR ==="

# Project name
PROJECT_NAME="dotnet-cont"

# Prompt for target platform
echo ""
echo "Select target platform:"
echo "1) AWS ECR"
echo "2) Docker Hub"
read -p "Enter choice (1 or 2): " PLATFORM_CHOICE

if [ "$PLATFORM_CHOICE" = "1" ]; then
    # AWS ECR
    read -p "Enter AWS region (e.g., us-east-1): " AWS_REGION
    read -p "Enter AWS account ID: " AWS_ACCOUNT_ID

    REGISTRY_URL="${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com"
    ECR_REPO="${PROJECT_NAME}"
    FULL_REGISTRY="${REGISTRY_URL}/${ECR_REPO}"

elif [ "$PLATFORM_CHOICE" = "2" ]; then
    # Docker Hub
    read -p "Enter Docker Hub username: " DOCKER_USERNAME
    FULL_REGISTRY="${DOCKER_USERNAME}/${PROJECT_NAME}"

else
    echo "Invalid choice."
    exit 1
fi

# Prompt for image tag
read -p "Enter image tag (press Enter for 'latest'): " IMAGE_TAG
if [ -z "$IMAGE_TAG" ]; then
    IMAGE_TAG="latest"
fi

# Sanitize image name
IMAGE_NAME=$(echo "$PROJECT_NAME" | tr '[:upper:]' '[:lower:]' | tr -cs 'a-z0-9' '-' | sed 's/^-*//;s/-*$//')
FULL_IMAGE_NAME="${FULL_REGISTRY}:${IMAGE_TAG}"

echo ""
echo "=== Build Configuration ==="
echo "Project: ${IMAGE_NAME}"
echo "Tag: ${IMAGE_TAG}"
echo "Full image name: ${FULL_IMAGE_NAME}"
echo ""

# Login
if [ "$PLATFORM_CHOICE" = "1" ]; then
    echo "=== Logging in to AWS ECR ==="
    aws ecr get-login-password --region "$AWS_REGION" | docker login --username AWS --password-stdin "$REGISTRY_URL"
    echo "ECR login successful."

    # Create repository if it doesn't exist
    aws ecr describe-repositories --repository-names "$ECR_REPO" --region "$AWS_REGION" >/dev/null 2>&1 || {
        echo "Creating ECR repository: ${ECR_REPO}"
        aws ecr create-repository --repository-name "$ECR_REPO" --region "$AWS_REGION"
    }
else
    echo "=== Logging in to Docker Hub ==="
    echo "$DOCKER_PASSWORD" | docker login --username "$DOCKER_USERNAME" --password-stdin
    echo "Docker Hub login successful."
fi

# Build
echo ""
echo "=== Building Docker image ==="
docker build -f Dockerfile -t "$FULL_IMAGE_NAME" .
echo "Build successful."

# Push
echo ""
echo "=== Pushing Docker image ==="
docker push "$FULL_IMAGE_NAME"
echo "Push successful."

echo ""
echo "=== Done ==="
echo "Image: ${FULL_IMAGE_NAME}"
