#!/bin/bash
# Deploy the pushed image to AWS EKS with kubectl.
# Run from the repository root: ./scripts/deploy-image.sh
set -e
set -o pipefail

APP_NAME="dotnet-contblockers"
NAMESPACE="dotnet-contblockers"

command -v aws >/dev/null 2>&1 || { echo "Error: the AWS CLI is required but not installed."; exit 1; }
command -v kubectl >/dev/null 2>&1 || { echo "Error: kubectl is required but not installed."; exit 1; }

read -r -p "Enter the AWS region (for example us-east-1): " AWS_REGION
read -r -p "Enter the EKS cluster name: " CLUSTER_NAME
read -r -p "Enter the image URI (registry/repository:tag): " IMAGE_URI

if [ -z "$AWS_REGION" ] || [ -z "$CLUSTER_NAME" ] || [ -z "$IMAGE_URI" ]; then
    echo "Error: the region, the cluster name and the image URI are required."
    exit 1
fi

read -r -p "Enter value for AppSettings__RefreshTokenTTL in days (or press Enter to skip, default 2): " APPSETTINGS__REFRESHTOKENTTL
APPSETTINGS__REFRESHTOKENTTL=${APPSETTINGS__REFRESHTOKENTTL:-2}

read -r -s -p "Enter value for AppSettings__Secret, the JWT signing secret: " JWT_SECRET
echo ""
if [ -z "$JWT_SECRET" ]; then
    echo "Error: AppSettings__Secret is required, the application cannot sign tokens without it."
    exit 1
fi

echo "Configuring kubectl for the cluster $CLUSTER_NAME in $AWS_REGION ..."
aws eks update-kubeconfig --region "$AWS_REGION" --name "$CLUSTER_NAME" || { echo "Error: could not configure kubectl for the EKS cluster."; exit 1; }
kubectl cluster-info || exit 1

# Keep the manifest with its placeholders: it is restored when the script ends
ORIGINAL_DEPLOYMENT=$(mktemp)
cp kubernetes/deployment.yaml "$ORIGINAL_DEPLOYMENT"
restore_manifest() {
    cp "$ORIGINAL_DEPLOYMENT" kubernetes/deployment.yaml
    rm -f "$ORIGINAL_DEPLOYMENT" kubernetes/deployment.yaml.bak
}
trap restore_manifest EXIT

echo "Applying the namespace ..."
kubectl apply -f kubernetes/namespace.yaml || { echo "Error: the namespace could not be applied."; exit 1; }

echo "Creating the Secret ${APP_NAME}-secrets ..."
kubectl create secret generic ${APP_NAME}-secrets -n ${NAMESPACE} --from-literal=AppSettings__Secret="$JWT_SECRET" --dry-run=client -o yaml | kubectl apply -f - || { echo "Error: the Secret could not be applied."; exit 1; }

echo "Filling in the placeholders ..."
sed -i.bak 's|{{IMAGE_URI}}|'"$IMAGE_URI"'|g' kubernetes/deployment.yaml
sed -i.bak 's|{{NAMESPACE}}|'"$NAMESPACE"'|g' kubernetes/deployment.yaml
sed -i.bak 's|{{APPSETTINGS__REFRESHTOKENTTL}}|'"$APPSETTINGS__REFRESHTOKENTTL"'|g' kubernetes/deployment.yaml
rm -f kubernetes/deployment.yaml.bak

echo "Applying the deployment, the service and the ingress ..."
kubectl apply -f kubernetes/deployment.yaml || { echo "Error: deployment.yaml could not be applied."; exit 1; }
kubectl apply -f kubernetes/service.yaml || { echo "Error: service.yaml could not be applied."; exit 1; }
kubectl apply -f kubernetes/ingress.yaml || { echo "Error: ingress.yaml could not be applied."; exit 1; }

echo "Waiting for the rollout ..."
if ! kubectl rollout status deployment/${APP_NAME} -n ${NAMESPACE} --timeout=300s; then
    echo "Error: the rollout failed. To go back to the previous version run:"
    echo "  kubectl rollout undo deployment/${APP_NAME} -n ${NAMESPACE}"
    echo "To investigate: kubectl describe pods -n ${NAMESPACE} and kubectl logs deployment/${APP_NAME} -n ${NAMESPACE}"
    exit 1
fi

kubectl get pods,svc,ingress -n ${NAMESPACE}

INGRESS_HOST=$(kubectl get ingress ${APP_NAME}-ingress -n ${NAMESPACE} -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' 2>/dev/null || true)
if [ -n "$INGRESS_HOST" ]; then
    echo "Application URL: http://${INGRESS_HOST}"
else
    echo "The load balancer address is not ready yet. Check later with: kubectl get ingress -n ${NAMESPACE}"
fi
echo "Health endpoint: /health"
echo "Rollback if needed: kubectl rollout undo deployment/${APP_NAME} -n ${NAMESPACE}"
