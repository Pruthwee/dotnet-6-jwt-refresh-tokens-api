#!/bin/bash
set -e
set -o pipefail

echo "=== DotnetBlocker Deploy to AWS EKS ==="

# Ask for AWS region
read -p "Enter AWS region (e.g., us-east-1): " AWS_REGION
if [ -z "$AWS_REGION" ]; then
    echo "Error: AWS region is required"
    exit 1
fi

# Ask for EKS cluster name
read -p "Enter EKS cluster name: " CLUSTER_NAME
if [ -z "$CLUSTER_NAME" ]; then
    echo "Error: EKS cluster name is required"
    exit 1
fi

# Ask for full image URI
read -p "Enter full image URI (registry/repo:tag): " IMAGE_URI
if [ -z "$IMAGE_URI" ]; then
    echo "Error: Image URI is required"
    exit 1
fi

NAMESPACE="dotnetblocker"

# Ask for AppSettings__Secret (credential) without echoing
read -s -p "Enter AppSettings__Secret (JWT signing secret): " APPSETTINGS_SECRET
echo ""
if [ -z "$APPSETTINGS_SECRET" ]; then
    echo "Error: AppSettings__Secret is required"
    exit 1
fi

echo "Configuring kubectl for EKS cluster..."
aws eks update-kubeconfig --region "$AWS_REGION" --name "$CLUSTER_NAME"

echo "Checking cluster connectivity..."
kubectl cluster-info || exit 1

echo "Applying namespace..."
kubectl apply -f kubernetes/namespace.yaml

echo "Creating Kubernetes Secret for credentials..."
kubectl create secret generic "${NAMESPACE}-secrets" \
    -n "$NAMESPACE" \
    --from-literal=appsettings-secret="$APPSETTINGS_SECRET" \
    --dry-run=client -o yaml | kubectl apply -f -

echo "Replacing placeholders in deployment.yaml..."
sed -i.bak 's|{{IMAGE_URI}}|'$IMAGE_URI'|g' kubernetes/deployment.yaml
sed -i.bak 's|{{NAMESPACE}}|'$NAMESPACE'|g' kubernetes/deployment.yaml
rm -f kubernetes/deployment.yaml.bak

echo "Applying deployment..."
kubectl apply -f kubernetes/deployment.yaml

echo "Applying service..."
kubectl apply -f kubernetes/service.yaml

echo "Applying ingress..."
kubectl apply -f kubernetes/ingress.yaml

echo "Waiting for deployment rollout..."
kubectl rollout status deployment/"$NAMESPACE" -n "$NAMESPACE"

echo "=== Deployment complete ==="
echo "Pods:"
kubectl get pods -n "$NAMESPACE"
echo ""
echo "Services:"
kubectl get svc -n "$NAMESPACE"
echo ""
echo "Ingress:"
kubectl get ingress -n "$NAMESPACE"
echo ""
echo "Application URL: http://dotnetblocker.example.com"
echo ""
echo "To rollback on failure:"
echo "  kubectl rollout undo deployment/${NAMESPACE} -n ${NAMESPACE}"
