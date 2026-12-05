# GKE final engineering report

## Executive summary

The existing local Kubernetes implementation was independently audited, corrected
and extended into a working GKE development environment. The application is
deployed in `us-central1-a` on a single-zone GKE Standard node with a dedicated
Neon PostgreSQL branch and Neon Object Storage, in-cluster RabbitMQ/Mailpit,
Secret Manager, Istio ambient mTLS, Argo CD and private access. GKE smoke (21/21) and workflow (19/19) suites pass, including real
Gemini calls, WebSocket, email, proofs, merchant synchronization, egress
allow/deny and dependency recovery.

The original implementation was directionally sound but not GKE-deployable: the
"production-shaped" overlay required external data services and a domain, the
image registry path was doubled, egress blocked GKE DNS/HBONE and ambient probe
SNAT, Argo CD's migration hook deadlocked on a fresh schema, and documentation
still claimed Kubernetes was deferred. Those issues are fixed.

## Independent audit

The local k3d cluster was found **stopped**; it was restarted without deleting
volumes and the 50/21/19/Helm-test suite passed. Phase 1 work was uncommitted on
`main`; it was moved to `feature/gke-production-delivery` in a series of commits.
The full finding list is in `independent-audit.md`.

## GKE readiness and architecture

GKE Standard zonal was selected over Autopilot because the stack needs a zonal
RWO volume for RabbitMQ, and because the low app requests would be mutated by
Autopilot. PostgreSQL and proof storage now use a dedicated Neon branch and
bucket, isolated from production by a separate `swiftdrop_gke` database and a
new `swiftdrop-gke-proofs` bucket. RabbitMQ/Mailpit remain in-cluster.

Artifact Registry replaces legacy GCR. Secrets come from Secret Manager via
External Secrets and Workload Identity. Argo CD renders the committed Helm chart.
Istio ambient provides mTLS without sidecars. External access is private through
`kubectl port-forward`; GCP has no free default domain, and public HTTPS was not
approved.

## Runtime status

| Item      | Value                                                                                 |
| --------- | ------------------------------------------------------------------------------------- |
| Cluster   | `swiftdrop-gke`, us-central1-a, 1.35.8, 1 node e2-standard-2                          |
| Argo CD   | Synced / Healthy                                                                      |
| Workloads | 11 Deployments + 1 StatefulSet (RabbitMQ) Ready; migration Job Complete               |
| Data      | Neon `gke-dev` branch + Neon Object Storage; RabbitMQ/Mailpit in-cluster; 1 PVC Bound |
| Mesh      | Istio ambient 1.31.3; HBONE + SPIFFE mTLS                                             |
| Access    | private gateway port-forward; no public Service/LB                                    |
| Budget    | $100/month, $10-step alerts                                                           |

## Problems and fixes

See `troubleshooting.md` for the full list: doubled registry path, CPU
scheduling, GKE DNS egress, ambient host-probe SNAT, HBONE NetworkPolicy,
PostSync migration deadlock, stuck Argo CD operation/Istiod rollout, and base
image CVEs. Every fix was reapplied and re-tested.

## Security

Restricted Pod Security, non-root, dropped capabilities, RuntimeDefault seccomp,
no service-account token, default-deny ingress/egress, ambient mTLS, Secret
Manager, least-privilege node/ESO identities, no public application Service, and
control-plane access restricted to the operator IP. OpenSSL HIGH CVEs were found
in the first images; runtimes were patched with `apk upgrade`, golang-migrate is
compiled with the repository's Go toolchain, and images rebuilt. The final tag
`gke-8b7b92a` has **zero** Artifact Analysis findings in all ten first-party
images, and third-party images are pinned by digest. Residual risks (public node
IP, single-node/no backup, third-party base CVEs, IP-based egress, Argo CD admin
secret, analyzer webhook overlap) are in `security-review.md`.

## Cost

Expected ~$58/month in us-central1: node ~$49, boot disk ~$5, RabbitMQ PVC
~$0.2, external IP ~$3.65, registry/egress/logging ~$1, control plane $73
offset by the $74.40 zonal free-tier credit, plus Neon branch/object-storage
usage in the existing account. Worst case without the credit ~$131/month. No
NAT, load balancer, static IP or managed database. See `cost-estimation.md`.

## Reproduction and teardown

`make gke-preflight`, `gke-provision`, `gke-bootstrap`, `gke-deploy`, `gke-test`,
`gke-status`, `gke-audit`, `gke-cleanup-plan`, `gke-cleanup`. The isolated
kubeconfig is `~/.kube/swiftdrop-gke`. Teardown requires
`CONFIRM_DELETE=swiftdrop-gke` and keeps the budget by default.

## Verdict

**PARTIALLY COMPLETED** in the production-readiness sense, **COMPLETE AND
VERIFIED as a GKE development deployment**. Production items (Cloud SQL/managed
broker, backups/HA, public TLS/domain, shared realtime/AI state) are explicitly
not implemented. The 15-minute GKE stability window passed with 91 iterations, zero failed
requests, zero restarts, zero OOMs, zero pressure and zero warning events; see
`test-results.md`. The live environment is intended to remain available for
about one month or until `make gke-cleanup` is run.
