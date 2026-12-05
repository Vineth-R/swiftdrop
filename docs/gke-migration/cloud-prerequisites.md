# Google Cloud prerequisites

## State at start

- Authenticated account: `emwee.co@gmail.com`.
- Project: `sharp-maker-516018-j7` ("Swift Drop"), number `827393111950`, organization `emwee-co-org`, project Owner.
- Billing enabled: `012FFB-8BE5B9-C5B19E`; the account has `roles/billing.admin`.
- Compute, GKE and Artifact Registry APIs were disabled; no GKE, compute, registry, SQL, bucket or service-account resources existed.
- `gke-gcloud-auth-plugin` was missing.
- Org policy `compute.restrictProtocolForwardingCreationForTypes` is set; no L4 forwarding/LB was used.

## Completed

1. Isolated gcloud configuration `swiftdrop-gke`, project/region/zone set.
2. Installed `gke-gcloud-auth-plugin`; isolated kubeconfig at `~/.kube/swiftdrop-gke`.
3. Enabled: compute, container, artifactregistry, iam, iamcredentials,
   cloudresourcemanager, secretmanager, billingbudgets, containerscanning.
4. Created VPC/subnet/secondary ranges and AR repository.
5. Created `swiftdrop-gke-node` (Artifact Registry reader + default node role) and
   `swiftdrop-eso` (secret-scoped Secret Accessor + Workload Identity binding).
6. Created Secret Manager secret `swiftdrop-gke-env` from `.env` (DB/Rabbit URLs
   composed for in-cluster services; Gemini and SMTP settings included).
7. Created a **$100/month budget** with 10 alerts at $10 increments.
8. Created the zonal Standard cluster with Workload Identity, DPv2, authorized
   control-plane network `112.135.73.22/32`, 1 node, 50 GB boot disk.

## Operator IP

The control plane is restricted to the operator's current public IP. If it
changes, update it:

```bash
gcloud container clusters update swiftdrop-gke --zone us-central1-a \
  --enable-master-authorized-networks \
  --master-authorized-networks="$(curl -fsS https://api.ipify.org)/32"
```
