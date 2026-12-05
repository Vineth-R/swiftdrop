#!/bin/sh
# Install/verify the GKE platform add-ons: namespace, Istio ambient, External
# Secrets, Argo CD, the SecretStore and the Argo CD Application.
set -eu
. "$(dirname "$0")/lib.sh"
require_gcloud
require_gke_context

kubectl apply -f "${ROOT_DIR}/infra/gke/namespace.yaml"

# Gateway API CRDs are required by ambient waypoints.
if ! kubectl get crd gateways.gateway.networking.k8s.io >/dev/null 2>&1; then
    kubectl apply --server-side -f https://github.com/kubernetes-sigs/gateway-api/releases/download/v1.6.0/experimental-install.yaml >/dev/null
fi

ISTIO_VERSION=1.31.3
if [ ! -x "/tmp/istio-${ISTIO_VERSION}/bin/istioctl" ]; then
    (cd /tmp && curl -sL https://istio.io/downloadIstio | ISTIO_VERSION="$ISTIO_VERSION" sh - >/dev/null)
fi
ISTIOCTL="/tmp/istio-${ISTIO_VERSION}/bin/istioctl"
if ! kubectl -n istio-system get deployment istiod >/dev/null 2>&1; then
    "$ISTIOCTL" install --set profile=ambient --set values.global.platform=gke --skip-confirmation \
        --set components.pilot.k8s.resources.requests.cpu=100m \
        --set components.pilot.k8s.resources.requests.memory=256Mi \
        --set components.pilot.k8s.resources.limits.cpu=500m \
        --set components.pilot.k8s.resources.limits.memory=512Mi \
        --set components.ztunnel.k8s.resources.requests.cpu=30m \
        --set components.ztunnel.k8s.resources.requests.memory=128Mi \
        --set components.ztunnel.k8s.resources.limits.cpu=300m \
        --set components.ztunnel.k8s.resources.limits.memory=384Mi \
        --set components.cni.k8s.resources.requests.cpu=10m \
        --set components.cni.k8s.resources.requests.memory=64Mi
else
    log "Istio ambient already installed"
fi

helm repo add external-secrets https://charts.external-secrets.io >/dev/null 2>&1 || true
helm repo add argo https://argoproj.github.io/argo-helm >/dev/null 2>&1 || true
helm repo update >/dev/null 2>&1

helm upgrade --install external-secrets external-secrets/external-secrets -n external-secrets --create-namespace \
    --version 2.15.0 --set installCRDs=true --set serviceAccount.name=external-secrets \
    --set "serviceAccount.annotations.iam\.gke\.io/gcp-service-account=swiftdrop-eso@${PROJECT_ID}.iam.gserviceaccount.com" \
    --set resources.requests.cpu=10m --set resources.requests.memory=48Mi --wait --timeout 5m

helm upgrade --install argocd argo/argo-cd -n argocd --create-namespace --version 10.20.0 \
    --set dex.enabled=false --set notifications.enabled=false --set applicationSet.enabled=false \
    --set controller.replicas=1 --set repoServer.replicas=1 --set server.replicas=1 --set redis.replicas=1 \
    --set controller.resources.requests.cpu=20m --set controller.resources.requests.memory=128Mi \
    --set repoServer.resources.requests.cpu=20m --set repoServer.resources.requests.memory=96Mi \
    --set server.resources.requests.cpu=20m --set server.resources.requests.memory=64Mi \
    --set redis.resources.requests.cpu=10m --set redis.resources.requests.memory=32Mi \
    --wait --timeout 10m

kubectl apply -f "${ROOT_DIR}/infra/gke/eso/cluster-secret-store.yaml"
kubectl -n argocd wait --for=condition=Ready pod -l app.kubernetes.io/name=argocd-server --timeout=300s >/dev/null 2>&1 || true
tag=$(sed -n 's/^[[:space:]]*tag:[[:space:]]*"\{0,1\}\([^"[:space:]]*\)"\{0,1\}/\1/p' "${ROOT_DIR}/helm/environments/values-gke-dev.yaml" | head -1)
if [ "$tag" = "bootstrap" ]; then
    log "image tag is still bootstrap; build images and update values before applying the Argo CD Application"
else
    kubectl apply -f "${ROOT_DIR}/infra/gke/argocd/application.yaml"
fi
log "add-ons installed; Argo CD Application applied when the image tag is set"
