#!/bin/bash
set -e
set -o pipefail

# Deploy script for dotnet-cont to AWS EKS
# Run from the repository root

echo "=== dotnet-cont Deployment to AWS EKS ==="

# Project name
PROJECT_NAME="dotnet-cont"

# Prompt for cluster details
read -p "Enter AWS region (e.g., us-east-1): " AWS_REGION
read -p "Enter EKS cluster name: " CLUSTER_NAME

# Prompt for image URI
read -p "Enter full image URI (registry/repo:tag): " IMAGE_URI

# Prompt for credentials
echo ""
echo "=== Credentials ==="
echo "These will be stored in a Kubernetes Secret."
echo ""

echo "The application needs AppSettings__Secret for JWT token signing."
read -s -p "Enter AppSettings__Secret: " APPSETTINGS_SECRET_VALUE
echo ""

# Configure kubectl
echo ""
echo "=== Configuring kubectl for EKS ==="
aws eks update-kubeconfig --region "$AWS_REGION" --name "$CLUSTER_NAME"
kubectl cluster-info || exit 1
echo "kubectl configured successfully."

# Apply namespace
echo ""
echo "=== Applying namespace ==="
kubectl apply -f kubernetes/namespace.yaml
echo "Namespace applied."

# Create Secret
echo ""
echo "=== Creating Kubernetes Secret ==="
kubectl create secret generic "${PROJECT_NAME}-secrets" \
    -n "${PROJECT_NAME}" \
    --from-literal="AppSettings__Secret=${APPSETTINGS_SECRET_VALUE}" \
    --dry-run=client -o yaml | kubectl apply -f -
echo "Secret created."

# Replace IMAGE_URI placeholder in deployment.yaml
echo ""
echo "=== Deploying application ==="
sed -i.bak "s|{{IMAGE_URI}}|${IMAGE_URI}|g" kubernetes/deployment.yaml
rm -f kubernetes/deployment.yaml.bak

# Apply deployment, service, and ingress
kubectl apply -f kubernetes/deployment.yaml
kubectl apply -f kubernetes/service.yaml
kubectl apply -f kubernetes/ingress.yaml

echo ""
echo "=== Waiting for deployment rollout ==="
kubectl rollout status deployment/"${PROJECT_NAME}" -n "${PROJECT_NAME}"

echo ""
echo "=== Deployment Status ==="
kubectl get pods,svc,ingress -n "${PROJECT_NAME}"

# Show application URL
echo ""
echo "=== Application URL ==="
echo "Once the ALB is provisioned, the application will be available at:"
echo "http://dotnet-cont.example.com"

echo ""
echo "=== Deployment Complete ==="
echo "To rollback: kubectl rollout undo deployment/${PROJECT_NAME} -n ${PROJECT_NAME}"
