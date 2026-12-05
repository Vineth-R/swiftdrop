#!/bin/sh
# Shared configuration and guards for the Kubernetes helper scripts.
# Source this file; do not execute it.
set -eu

ROOT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
export ROOT_DIR

K3D_CLUSTER_NAME=${K3D_CLUSTER_NAME:-swiftdrop}
K8S_CONTEXT=${K8S_CONTEXT:-k3d-${K3D_CLUSTER_NAME}}
K8S_NAMESPACE=${K8S_NAMESPACE:-swiftdrop}
K8S_RELEASE=${K8S_RELEASE:-swiftdrop}
K8S_HELM_CHART=${K8S_HELM_CHART:-${ROOT_DIR}/helm/swiftdrop}
K8S_VALUES_LOCAL=${K8S_VALUES_LOCAL:-${ROOT_DIR}/helm/environments/values-local.yaml}
K8S_VALUES_SECRETS=${K8S_VALUES_SECRETS:-${ROOT_DIR}/helm/environments/values-local-secrets.yaml}
K8S_VALUES_GKE=${K8S_VALUES_GKE:-${ROOT_DIR}/helm/environments/values-gke.yaml}
K8S_REGISTRY_HOST=${K8S_REGISTRY_HOST:-localhost:5001}
K8S_REGISTRY_CLUSTER=${K8S_REGISTRY_CLUSTER:-k3d-${K3D_CLUSTER_NAME}-registry.localhost:5001}
K8S_IMAGE_TAG=${K8S_IMAGE_TAG:-dev-$(git -C "${ROOT_DIR}" rev-parse --short HEAD 2>/dev/null || echo local)}
K8S_IMAGE_PLATFORM=${K8S_IMAGE_PLATFORM:-}
export K3D_CLUSTER_NAME K8S_CONTEXT K8S_NAMESPACE K8S_RELEASE K8S_HELM_CHART \
    K8S_VALUES_LOCAL K8S_VALUES_SECRETS K8S_VALUES_GKE K8S_REGISTRY_HOST \
    K8S_REGISTRY_CLUSTER K8S_IMAGE_TAG K8S_IMAGE_PLATFORM

log() { printf '%s\n' "$*"; }

die() {
    printf 'error: %s\n' "$*" >&2
    exit 1
}

require_cmd() {
    for cmd in "$@"; do
        command -v "$cmd" >/dev/null 2>&1 || die "required command not found: $cmd"
    done
}

require_docker() {
    require_cmd docker
    docker info >/dev/null 2>&1 || die "Docker is not running. Start Docker Desktop and retry."
}

# Refuse to touch any cluster that is not the dedicated local SwiftDrop cluster.
require_context() {
    require_cmd kubectl
    current=$(kubectl config current-context 2>/dev/null || true)
    if [ "$current" != "$K8S_CONTEXT" ]; then
        die "refusing to run against Kubernetes context '${current:-<none>}'; expected '$K8S_CONTEXT'. Run 'kubectl config use-context $K8S_CONTEXT'."
    fi
}

require_cluster() {
    require_context
    kubectl get node >/dev/null 2>&1 || die "cluster '$K3D_CLUSTER_NAME' is not reachable"
}

# Load a simple KEY=VALUE env file without executing it.
load_env_file() {
    file=$1
    [ -f "$file" ] || return 0
    while IFS= read -r line || [ -n "$line" ]; do
        case "$line" in
            '' | '#'*) continue ;;
        esac
        key=${line%%=*}
        value=${line#*=}
        case "$key" in
            *[!A-Za-z0-9_]*) continue ;;
        esac
        # Strip a single pair of surrounding quotes.
        case "$value" in
            \"*\") value=${value#\"}; value=${value%\"} ;;
            \'*\') value=${value#\'}; value=${value%\'} ;;
        esac
        eval "export ${key}=\${value}"
    done <"$file"
}

yaml_quote() {
    # Emit a double-quoted YAML scalar, escaping backslash and double quote.
    printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' -e 's/^/"/' -e 's/$/"/'
}
