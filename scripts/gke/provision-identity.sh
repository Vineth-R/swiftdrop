#!/bin/sh
# Create the least-privilege node and External Secrets identities, and the
# Artifact Registry repository.
set -eu
. "$(dirname "$0")/lib.sh"
require_gcloud

for sa in swiftdrop-gke-node swiftdrop-eso; do
    if gcloud iam service-accounts describe "${sa}@${PROJECT_ID}.iam.gserviceaccount.com" --project="$PROJECT_ID" >/dev/null 2>&1; then
        log "service account $sa exists"
    else
        gcloud iam service-accounts create "$sa" --display-name="SwiftDrop ${sa#swiftdrop-}" --project="$PROJECT_ID"
    fi
done

for role in roles/container.defaultNodeServiceAccount roles/artifactregistry.reader; do
    gcloud projects add-iam-policy-binding "$PROJECT_ID" \
        --member="serviceAccount:swiftdrop-gke-node@${PROJECT_ID}.iam.gserviceaccount.com" \
        --role="$role" --condition=None >/dev/null
done

if gcloud artifacts repositories describe "$ARTIFACT_REPOSITORY" --location="$REGION" --project="$PROJECT_ID" >/dev/null 2>&1; then
    log "artifact repository $ARTIFACT_REPOSITORY exists"
else
    gcloud artifacts repositories create "$ARTIFACT_REPOSITORY" \
        --repository-format=docker --location="$REGION" \
        --description="SwiftDrop application images" --mode=standard-repository \
        --project="$PROJECT_ID"
fi
