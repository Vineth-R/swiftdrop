#!/bin/sh
# Read-only GKE development preflight.
set -eu
. "$(dirname "$0")/lib.sh"

require_cmd gcloud kubectl helm docker git
require_cmd gke-gcloud-auth-plugin
require_gcloud

log "gcloud project: $(gcloud config get-value project)"
log "account: $(gcloud config get-value account)"
gcloud billing projects describe "$PROJECT_ID" --format='value(billingEnabled,billingAccountName)' | sed 's/^/billing: /'
gcloud services list --enabled --project="$PROJECT_ID" --format='value(config.name)' | grep -E '^(container|compute|artifactregistry|secretmanager)\.googleapis\.com$' | sed 's/^/api: /'
gcloud artifacts repositories describe "$ARTIFACT_REPOSITORY" --location="$REGION" --project="$PROJECT_ID" --format='value(name,format)' 2>/dev/null | sed 's/^/registry: /' || log "registry: missing"
gcloud container clusters describe "$CLUSTER_NAME" --zone="$ZONE" --project="$PROJECT_ID" --format='value(name,currentMasterVersion,status,currentNodeCount)' 2>/dev/null | sed 's/^/cluster: /' || log "cluster: missing"
gcloud billing budgets list --billing-account=012FFB-8BE5B9-C5B19E --format='value(displayName,amount.specifiedAmount.units)' 2>/dev/null | sed 's/^/budget: /' || true
log "preflight complete"
