#!/bin/sh
# Enable only the APIs required by the approved GKE development architecture.
set -eu
. "$(dirname "$0")/lib.sh"
require_gcloud

gcloud services enable \
    compute.googleapis.com container.googleapis.com artifactregistry.googleapis.com \
    iam.googleapis.com iamcredentials.googleapis.com cloudresourcemanager.googleapis.com \
    secretmanager.googleapis.com billingbudgets.googleapis.com containerscanning.googleapis.com \
    --project="$PROJECT_ID"
log "required APIs enabled"
