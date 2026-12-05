#!/bin/sh
# Destroy only the resources created for this GKE development deployment.
# Requires CONFIRM_DELETE=swiftdrop-gke. Never deletes the billing budget.
set -eu
. "$(dirname "$0")/lib.sh"
require_gcloud

if [ "${CONFIRM_DELETE:-}" != "swiftdrop-gke" ]; then
    die "refusing to delete. Re-run with CONFIRM_DELETE=swiftdrop-gke make gke-cleanup"
fi

log "deleting Argo CD application (cascades to application resources)"
kubectl -n argocd delete application swiftdrop --ignore-not-found --wait=false >/dev/null 2>&1 || true
for i in $(seq 1 60); do kubectl -n argocd get application swiftdrop >/dev/null 2>&1 || break; sleep 2; done
log "deleting namespace swiftdrop (including PVCs and their PDs)"
kubectl delete namespace swiftdrop --ignore-not-found --wait=false >/dev/null 2>&1 || true
for i in $(seq 1 60); do kubectl get namespace swiftdrop >/dev/null 2>&1 || break; sleep 2; done

if gcloud container clusters describe "$CLUSTER_NAME" --zone="$ZONE" --project="$PROJECT_ID" >/dev/null 2>&1; then
    log "deleting GKE cluster $CLUSTER_NAME"
    gcloud container clusters delete "$CLUSTER_NAME" --zone="$ZONE" --project="$PROJECT_ID" --quiet
fi

log "deleting leftover PVC disks in $ZONE"
for disk in $(gcloud compute disks list --project="$PROJECT_ID" --filter="zone:${ZONE} AND name~^pvc-" --format='value(name)'); do
    gcloud compute disks delete "$disk" --zone="$ZONE" --project="$PROJECT_ID" --quiet || true
done

log "deleting service accounts and IAM bindings"
for sa in swiftdrop-eso swiftdrop-gke-node; do
    gcloud iam service-accounts delete "${sa}@${PROJECT_ID}.iam.gserviceaccount.com" --project="$PROJECT_ID" --quiet 2>/dev/null || true
done

if [ "${DELETE_SECRET:-0}" = "1" ]; then
    log "deleting Secret Manager secret"
    gcloud secrets delete swiftdrop-gke-env --project="$PROJECT_ID" --quiet 2>/dev/null || true
fi
if [ "${DELETE_IMAGES:-0}" = "1" ]; then
    log "deleting Artifact Registry repository"
    gcloud artifacts repositories delete "$ARTIFACT_REPOSITORY" --location="$REGION" --project="$PROJECT_ID" --quiet 2>/dev/null || true
fi

log "deleting firewall rules for the network"
for rule in $(gcloud compute firewall-rules list --project="$PROJECT_ID" --filter="network:swiftdrop-vpc" --format='value(name)'); do
    gcloud compute firewall-rules delete "$rule" --project="$PROJECT_ID" --quiet || true
done
log "deleting subnet and VPC"
gcloud compute networks subnets delete swiftdrop-us-central1 --region="$REGION" --project="$PROJECT_ID" --quiet 2>/dev/null || true
gcloud compute networks delete swiftdrop-vpc --project="$PROJECT_ID" --quiet 2>/dev/null || true

log "teardown complete (budget intentionally retained)"
"${ROOT_DIR}/scripts/gke/audit.sh" || true
