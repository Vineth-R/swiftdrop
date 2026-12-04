#!/bin/sh
# Create the dedicated VPC, subnet and secondary ranges used by GKE.
set -eu
. "$(dirname "$0")/lib.sh"
require_gcloud

if gcloud compute networks describe swiftdrop-vpc --project="$PROJECT_ID" >/dev/null 2>&1; then
    log "network swiftdrop-vpc exists"
else
    gcloud compute networks create swiftdrop-vpc --subnet-mode=custom \
        --description="SwiftDrop GKE development VPC" --project="$PROJECT_ID"
fi

if gcloud compute networks subnets describe swiftdrop-us-central1 --region="$REGION" --project="$PROJECT_ID" >/dev/null 2>&1; then
    log "subnet swiftdrop-us-central1 exists"
else
    gcloud compute networks subnets create swiftdrop-us-central1 \
        --network=swiftdrop-vpc --region="$REGION" --range=10.10.0.0/20 \
        --secondary-range=pods=10.20.0.0/14,services=10.24.0.0/20 \
        --enable-private-ip-google-access \
        --description="SwiftDrop GKE us-central1 subnet" --project="$PROJECT_ID"
fi
