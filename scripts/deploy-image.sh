#!/bin/bash
# Deploys the pushed DotnetContWithBlock image to AWS EKS.
# Run from the repository root: ./scripts/deploy-image.sh
set -e
set -o pipefail

APP_NAME="dotnetcontwithblock"
NAMESPACE="dotnetcontwithblock"

echo "=== Deploy $APP_NAME to AWS EKS ==="

command -v aws >/dev/null 2>&1 || { echo "ERROR: the AWS CLI is not installed"; exit 1; }
command -v kubectl >/dev/null 2>&1 || { echo "ERROR: kubectl is not installed"; exit 1; }

read -r -p "Enter the AWS region (for example us-east-1): " AWS_REGION
read -r -p "Enter the EKS cluster name: " CLUSTER_NAME
read -r -p "Enter the image URI (registry/repository:tag, as pushed by build-push.sh): " IMAGE_URI

if [ -z "$AWS_REGION" ] || [ -z "$CLUSTER_NAME" ] || [ -z "$IMAGE_URI" ]; then
    echo "ERROR: region, cluster name and image URI are required"
    exit 1
fi

# Environment variables of the application
read -r -p "Enter value for APPSETTINGS_REFRESHTOKENTTL, the refresh token lifetime in days (or press Enter to skip): " APPSETTINGS_REFRESHTOKENTTL
APPSETTINGS_REFRESHTOKENTTL=${APPSETTINGS_REFRESHTOKENTTL:-2}

# Credential: the JWT signing secret
read -r -s -p "Enter value for AppSettings__Secret, the JWT signing secret (input hidden): " APPSETTINGS_SECRET
echo
if [ -z "$APPSETTINGS_SECRET" ]; then
    echo "ERROR: the JWT signing secret is required"
    exit 1
fi

echo "Configuring kubectl for cluster $CLUSTER_NAME ..."
aws eks update-kubeconfig --region "$AWS_REGION" --name "$CLUSTER_NAME" || { echo "ERROR: could not configure kubectl for the cluster"; exit 1; }
kubectl cluster-info || exit 1

echo "Applying the namespace ..."
kubectl apply -f kubernetes/namespace.yaml || { echo "ERROR: namespace failed"; exit 1; }

echo "Creating the Secret ${APP_NAME}-secrets ..."
kubectl create secret generic "${APP_NAME}-secrets" -n "$NAMESPACE" \
    --from-literal=AppSettings__Secret="$APPSETTINGS_SECRET" \
    --dry-run=client -o yaml | kubectl apply -f - || { echo "ERROR: secret failed"; exit 1; }

echo "Filling in the placeholders ..."
sed -i.bak 's|{{IMAGE_URI}}|'"$IMAGE_URI"'|g' kubernetes/deployment.yaml
sed -i.bak 's|{{NAMESPACE}}|'"$NAMESPACE"'|g' kubernetes/deployment.yaml
sed -i.bak 's|{{APPSETTINGS_REFRESHTOKENTTL}}|'"$APPSETTINGS_REFRESHTOKENTTL"'|g' kubernetes/deployment.yaml
rm -f kubernetes/deployment.yaml.bak

echo "Applying the deployment, service and ingress ..."
kubectl apply -f kubernetes/deployment.yaml || { echo "ERROR: deployment failed"; exit 1; }
kubectl apply -f kubernetes/service.yaml || { echo "ERROR: service failed"; exit 1; }
kubectl apply -f kubernetes/ingress.yaml || { echo "ERROR: ingress failed"; exit 1; }

echo "Waiting for the rollout ..."
if ! kubectl rollout status deployment/$APP_NAME -n $NAMESPACE --timeout=300s; then
    echo "ERROR: the rollout failed. To roll back run"
    echo "  kubectl rollout undo deployment/$APP_NAME -n $NAMESPACE"
    echo "To inspect run"
    echo "  kubectl describe pods -n $NAMESPACE"
    echo "  kubectl logs deployment/$APP_NAME -n $NAMESPACE"
    exit 1
fi

kubectl get pods,svc,ingress -n $NAMESPACE

INGRESS_HOST=$(kubectl get ingress ${APP_NAME}-ingress -n $NAMESPACE -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' 2>/dev/null || true)
if [ -n "$INGRESS_HOST" ]; then
    echo "Application URL: http://$INGRESS_HOST (health check at /health)"
else
    echo "The load balancer address is not ready yet. Check again with"
    echo "  kubectl get ingress -n $NAMESPACE"
fi

echo "Rollback if needed: kubectl rollout undo deployment/$APP_NAME -n $NAMESPACE"
