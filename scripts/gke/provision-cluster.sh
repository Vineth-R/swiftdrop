#!/bin/sh
# Create the single-zone GKE Standard development cluster and write an isolated
# kubeconfig. Idempotent.
set -eu
. "$(dirname "$0")/lib.sh"
require_gcloud
require_cmd gke-gcloud-auth-plugin

client_ip=${CLIENT_IP:-$(curl -fsS https://api.ipify.org)}
log "authorizing control-plane access from ${client_ip}/32"
if gcloud container clusters describe "$CLUSTER_NAME" --zone="$ZONE" --project="$PROJECT_ID" >/dev/null 2>&1; then
    log "cluster $CLUSTER_NAME already exists"
else
    gcloud container clusters create "$CLUSTER_NAME" \
        --zone="$ZONE" --project="$PROJECT_ID" \
        --network=swiftdrop-vpc --subnetwork=swiftdrop-us-central1 \
        --cluster-secondary-range-name=pods --services-secondary-range-name=services \
        --enable-ip-alias --release-channel=stable \
        --machine-type=e2-standard-2 --num-nodes=1 \
        --disk-size=50 --disk-type=pd-balanced \
        --enable-dataplane-v2 \
        --workload-pool="${PROJECT_ID}.svc.id.goog" \
        --service-account="swiftdrop-gke-node@${PROJECT_ID}.iam.gserviceaccount.com" \
        --scopes=cloud-platform \
        --enable-master-authorized-networks \
        --master-authorized-networks="${client_ip}/32" \
        --labels=swiftdrop-managed=true,environment=dev \
        --node-labels=swiftdrop-managed=true,environment=dev \
        --enable-autorepair --enable-autoupgrade \
        --logging=SYSTEM,WORKLOAD --monitoring=SYSTEM
fi

mkdir -p "$(dirname "$KUBECONFIG")"
export KUBECONFIG
gcloud container clusters get-credentials "$CLUSTER_NAME" --zone="$ZONE" --project="$PROJECT_ID"
kubectl config use-context "$EXPECTED_CONTEXT" >/dev/null
kubectl get nodes -o wide
