#!/bin/sh
# Create (or start) the dedicated local k3d cluster and its image registry.
set -eu
. "$(dirname "$0")/lib.sh"

require_docker
require_cmd k3d kubectl helm

registry_name="k3d-${K3D_CLUSTER_NAME}-registry.localhost"
if docker inspect "$registry_name" >/dev/null 2>&1; then
    log "registry $registry_name already exists"
    if [ "$(docker inspect -f '{{.State.Running}}' "$registry_name")" != "true" ]; then
        log "starting registry $registry_name"
        docker start "$registry_name" >/dev/null
    fi
else
    log "creating registry ${K3D_CLUSTER_NAME}-registry.localhost on host port 5001"
    k3d registry create "${K3D_CLUSTER_NAME}-registry.localhost" --port 5001
fi

if k3d cluster list 2>/dev/null | awk 'NR > 1 { print $1 }' | grep -qx "$K3D_CLUSTER_NAME"; then
    log "cluster $K3D_CLUSTER_NAME already exists; starting it"
    k3d cluster start "$K3D_CLUSTER_NAME" >/dev/null
else
    log "creating cluster $K3D_CLUSTER_NAME from infra/k3d/cluster.yaml"
    k3d cluster create --config "${ROOT_DIR}/infra/k3d/cluster.yaml"
fi

kubectl config use-context "$K8S_CONTEXT" >/dev/null
log "waiting for the node to become Ready"
kubectl wait --for=condition=Ready "node/k3d-${K3D_CLUSTER_NAME}-server-0" --timeout=300s

log "waiting for core system workloads"
for component in coredns traefik metrics-server local-path-provisioner; do
    kubectl -n kube-system wait --for=condition=Available "deployment/$component" --timeout=300s 2>/dev/null ||
        kubectl -n kube-system wait --for=condition=Available "deployment/${component}-${K3D_CLUSTER_NAME}" --timeout=300s 2>/dev/null ||
        log "warning: could not confirm deployment/$component is Available (check kubectl -n kube-system get pods)"
done

kubectl apply -f "${ROOT_DIR}/infra/kubernetes/namespace.yaml"
log "namespace $K8S_NAMESPACE is ready (Pod Security Admission: restricted)"
kubectl get nodes -o wide
