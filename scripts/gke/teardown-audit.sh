#!/bin/sh
# Audited GKE teardown: capture inventory, optionally destroy, then capture
# post-destroy state and GCP audit-log delete events into a versioned GCS bucket.
#
# Default is audit-only. Set CONFIRM_DELETE=swiftdrop-gke to actually destroy.
set -eu
. "$(dirname "$0")/lib.sh"
require_gcloud
require_gke_context

AUDIT_BUCKET=${AUDIT_BUCKET:-swiftdrop-teardown-audit-827393111950}
stamp=$(date -u +%Y%m%dT%H%M%SZ)
out="${ROOT_DIR}/audit/teardown-${stamp}"
mkdir -p "$out"
started=$(date -u +%Y-%m-%dT%H:%M:%SZ)

inventory() {
    name=$1
    gcloud container clusters describe "$CLUSTER_NAME" --zone "$ZONE" --project "$PROJECT_ID" --format=json >"$out/cluster-${name}.json" 2>/dev/null || true
    gcloud compute instances list --project "$PROJECT_ID" --format=json >"$out/instances-${name}.json" 2>/dev/null || true
    gcloud compute disks list --project "$PROJECT_ID" --format=json >"$out/disks-${name}.json" 2>/dev/null || true
    gcloud compute addresses list --project "$PROJECT_ID" --format=json >"$out/addresses-${name}.json" 2>/dev/null || true
    gcloud artifacts repositories list --project "$PROJECT_ID" --location "$REGION" --format=json >"$out/artifact-registry-${name}.json" 2>/dev/null || true
    gcloud secrets list --project "$PROJECT_ID" --format=json >"$out/secrets-${name}.json" 2>/dev/null || true
    gcloud iam service-accounts list --project "$PROJECT_ID" --format=json >"$out/service-accounts-${name}.json" 2>/dev/null || true
    gcloud billing budgets list --billing-account "${BILLING_ACCOUNT:-012FFB-8BE5B9-C5B19E}" --format=json >"$out/budgets-${name}.json" 2>/dev/null || true
    kubectl -n "$K8S_NAMESPACE" get all,netpol,pvc,externalsecret,gateway,httproute,rollout -o json >"$out/workloads-${name}.json" 2>/dev/null || true
}

inventory before

if [ "${CONFIRM_DELETE:-}" = "swiftdrop-gke" ]; then
    log "destroying GKE resources with confirmation"
    CONFIRM_DELETE=swiftdrop-gke "${ROOT_DIR}/scripts/gke/teardown.sh" >"$out/destroy.log" 2>&1 || true
else
    log "audit-only mode: set CONFIRM_DELETE=swiftdrop-gke to destroy"
fi

inventory after
ended=$(date -u +%Y-%m-%dT%H:%M:%SZ)
gcloud logging read "timestamp>=\"${started}\" AND timestamp<=\"${ended}\" AND protoPayload.methodName:\"delete\"" \
    --project "$PROJECT_ID" --format=json --limit=1000 >"$out/gcp-delete-audit.json" 2>/dev/null || true
{
    echo "# GKE teardown audit"
    echo
    echo "- Started: $started"
    echo "- Ended: $ended"
    echo "- Project: $PROJECT_ID"
    echo "- Cluster: $CLUSTER_NAME ($ZONE)"
    echo "- Destroy executed: $([ "${CONFIRM_DELETE:-}" = "swiftdrop-gke" ] && echo yes || echo no)"
    echo "- Neon data is external and is **not** deleted by this teardown."
    echo
    echo "Artifacts: cluster, compute, disks, addresses, registry, secrets, service accounts, budgets, Kubernetes workload inventory, GCP delete audit events, destroy log."
} >"$out/summary.md"
gcloud storage cp --recursive "$out" "gs://${AUDIT_BUCKET}/${stamp}/" >/dev/null 2>&1 || true
log "audit written to ${out} and gs://${AUDIT_BUCKET}/${stamp}/"
