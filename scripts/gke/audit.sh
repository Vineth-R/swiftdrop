#!/bin/sh
# Inventory the SwiftDrop GKE development resources and flag leftovers.
set -eu
. "$(dirname "$0")/lib.sh"
require_gcloud
require_cmd kubectl

printf '\n== cluster ==\n'
gcloud container clusters list --project="$PROJECT_ID" --filter="name=${CLUSTER_NAME}" --format='table(name,location,status,currentMasterVersion,currentNodeCount)'

printf '\n== compute ==\n'
gcloud compute instances list --project="$PROJECT_ID" --filter="name~gke-${CLUSTER_NAME}" --format='table(name,zone,machineType,status)'
gcloud compute disks list --project="$PROJECT_ID" --format='table(name,zone,sizeGb,status,users)' | head -20
gcloud compute addresses list --project="$PROJECT_ID" --format='table(name,region,address,status)'

printf '\n== load balancing / NAT (should be empty) ==\n'
gcloud compute forwarding-rules list --project="$PROJECT_ID" --format='table(name,region,IPAddress)' | head -10
gcloud compute routers list --project="$PROJECT_ID" --format='table(name,region)' | head -10

printf '\n== registry ==\n'
gcloud artifacts repositories list --project="$PROJECT_ID" --location="$REGION" --format='table(name,format,mode,sizeBytes)' | head -10

printf '\n== secret manager ==\n'
gcloud secrets list --project="$PROJECT_ID" --filter="name:swiftdrop" --format='table(name,createTime)' | head -10

printf '\n== service accounts ==\n'
gcloud iam service-accounts list --project="$PROJECT_ID" --filter="email~swiftdrop" --format='table(email,disabled)'

printf '\n== kubernetes ==\n'
if kubectl config current-context >/dev/null 2>&1; then
    kubectl -n swiftdrop get pods,pvc,services,ingress --no-headers 2>/dev/null | head -30 || true
    public=$(kubectl -n swiftdrop get services --no-headers 2>/dev/null | awk '$2=="LoadBalancer" || $2=="NodePort" {print $1}')
    [ -z "$public" ] || printf 'WARN public application services: %s\n' "$public" >&2
fi

printf '\n== budget ==\n'
gcloud billing budgets list --billing-account=012FFB-8BE5B9-C5B19E --format='table(displayName,amount.specifiedAmount.units)' 2>/dev/null | head -5 || true
