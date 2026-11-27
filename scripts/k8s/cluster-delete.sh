#!/bin/sh
# Delete the local cluster and registry. Destructive: requires an explicit
# confirmation so it can never remove an unrelated cluster by accident.
set -eu
. "$(dirname "$0")/lib.sh"

require_cmd k3d
if [ "${CONFIRM_DELETE:-}" != "$K3D_CLUSTER_NAME" ]; then
    die "refusing to delete. Re-run with CONFIRM_DELETE=${K3D_CLUSTER_NAME} make k8s-cluster-delete"
fi

current=$(kubectl config current-context 2>/dev/null || true)
if [ -n "$current" ] && [ "$current" != "$K8S_CONTEXT" ]; then
    die "current context is '$current'; switch to '$K8S_CONTEXT' before deleting"
fi

if k3d cluster list 2>/dev/null | awk 'NR > 1 { print $1 }' | grep -qx "$K3D_CLUSTER_NAME"; then
    log "deleting cluster $K3D_CLUSTER_NAME"
    k3d cluster delete "$K3D_CLUSTER_NAME"
else
    log "cluster $K3D_CLUSTER_NAME does not exist"
fi

if k3d registry list 2>/dev/null | awk 'NR > 1 { print $1 }' | grep -qx "k3d-${K3D_CLUSTER_NAME}-registry.localhost"; then
    log "deleting registry k3d-${K3D_CLUSTER_NAME}-registry.localhost"
    k3d registry delete "k3d-${K3D_CLUSTER_NAME}-registry.localhost"
fi

log "cleanup complete. Persistent data inside the cluster was deleted with it."
