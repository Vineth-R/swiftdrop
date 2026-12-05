# OpenTofu stacks

Two independently planned stacks with GCS remote state:

- `gcp/` — imported GCP network, GKE cluster/node pool, Artifact Registry,
  Secret Manager, static IP, Certificate Manager, audit/state buckets, GitHub
  Workload Identity, service accounts, firewalls and budget.
- `neon/` — imported Neon `gke-dev` branch, `swiftdrop_gke` database,
  `swiftdrop-gke-proofs` bucket and branch-scoped storage credential.

State is stored in `gs://swiftdrop-tofu-state-827393111950` (`gcp/`, `neon/`).
The state bucket and audit bucket have versioning and restricted access.

## Usage

```sh
cd infra/tofu/gcp
tofu init
tofu plan

cd ../neon
set -a; . ../../../.env; set +a
tofu init
tofu plan
```

Both stacks currently report **No changes**. The GCP import uses lifecycle
guards for fields that GKE/GCP controllers own, so a plan does not try to
rewrite controller-managed values. The Neon stack uses `prevent_destroy` on the
branch, database, bucket and credential.

The Neon API key is read from `NEON_API_KEY` and is never committed.
