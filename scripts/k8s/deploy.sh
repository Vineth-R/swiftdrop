#!/bin/sh
# Install or upgrade the SwiftDrop release on the local k3d cluster.
set -eu
. "$(dirname "$0")/lib.sh"

require_cmd helm kubectl curl
require_cluster

if [ ! -f "$K8S_VALUES_SECRETS" ]; then
    log "generating local secrets values from .env"
    "${ROOT_DIR}/scripts/k8s/secrets.sh"
fi

# Fail fast if the image tag was never pushed to the local registry.
missing=""
for service in identity parcel pricing merchant realtime ai-assistant notification-worker webhook-worker web migrations; do
    if ! curl -fsS "http://${K8S_REGISTRY_HOST}/v2/swiftdrop/${service}/tags/list" 2>/dev/null | grep -q "\"${K8S_IMAGE_TAG}\""; then
        missing="$missing $service"
    fi
done
if [ -n "$missing" ]; then
    die "images for tag ${K8S_IMAGE_TAG} are missing from the registry:${missing}. Run 'make k8s-images'."
fi

log "resolving chart dependencies"
helm dependency build "$K8S_HELM_CHART" >/dev/null

log "applying namespace $K8S_NAMESPACE"
kubectl apply -f "${ROOT_DIR}/infra/kubernetes/namespace.yaml" >/dev/null

log "installing/upgrading release $K8S_RELEASE (tag ${K8S_IMAGE_TAG})"
helm upgrade --install "$K8S_RELEASE" "$K8S_HELM_CHART" \
    --namespace "$K8S_NAMESPACE" \
    --history-max 5 \
    --wait \
    --timeout 10m \
    -f "$K8S_VALUES_LOCAL" \
    -f "$K8S_VALUES_SECRETS" \
    --set "global.image.tag=${K8S_IMAGE_TAG}" \
    --set "global.image.registry=${K8S_REGISTRY_CLUSTER}"

log "release deployed"
kubectl -n "$K8S_NAMESPACE" get pods,jobs,pvc
log "gateway: http://localhost:8080"
