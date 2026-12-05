#!/bin/sh
# Shared configuration and guards for the GKE helper scripts.
set -eu

ROOT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
export ROOT_DIR

PROJECT_ID=${PROJECT_ID:-sharp-maker-516018-j7}
REGION=${REGION:-us-central1}
ZONE=${ZONE:-us-central1-a}
CLUSTER_NAME=${CLUSTER_NAME:-swiftdrop-gke}
K8S_NAMESPACE=${K8S_NAMESPACE:-swiftdrop}
K8S_RELEASE=${K8S_RELEASE:-swiftdrop}
K8S_SECRET_NAME=${K8S_SECRET_NAME:-swiftdrop-secrets}
ARTIFACT_REPOSITORY=${ARTIFACT_REPOSITORY:-swiftdrop}
REGISTRY=${REGISTRY:-us-central1-docker.pkg.dev/${PROJECT_ID}/${ARTIFACT_REPOSITORY}}
KUBECONFIG=${KUBECONFIG:-${HOME}/.kube/swiftdrop-gke}
export PROJECT_ID REGION ZONE CLUSTER_NAME K8S_NAMESPACE K8S_RELEASE K8S_SECRET_NAME ARTIFACT_REPOSITORY REGISTRY KUBECONFIG

EXPECTED_CONTEXT="gke_${PROJECT_ID}_${ZONE}_${CLUSTER_NAME}"

log() { printf '%s\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

require_cmd() {
    for cmd in "$@"; do command -v "$cmd" >/dev/null 2>&1 || die "required command not found: $cmd"; done
}

require_gcloud() {
    require_cmd gcloud kubectl
    [ "$(gcloud config get-value project 2>/dev/null)" = "$PROJECT_ID" ] ||
        die "active gcloud project is not ${PROJECT_ID}; run: gcloud config set project ${PROJECT_ID}"
}

require_gke_context() {
    require_cmd kubectl
    current=$(kubectl config current-context 2>/dev/null || true)
    [ "$current" = "$EXPECTED_CONTEXT" ] ||
        die "refusing to run against '${current:-<none>}'; expected '${EXPECTED_CONTEXT}' (KUBECONFIG=${KUBECONFIG})"
}

load_env_file() {
    file=$1
    [ -f "$file" ] || return 0
    while IFS= read -r line || [ -n "$line" ]; do
        case "$line" in '' | '#'*) continue ;; esac
        key=${line%%=*}; value=${line#*=}
        case "$key" in *[!A-Za-z0-9_]*) continue ;; esac
        case "$value" in \"*\") value=${value#\"}; value=${value%\"} ;; \'*\') value=${value#\'}; value=${value%\'} ;; esac
        eval "export ${key}=\${value}"
    done <"$file"
}
