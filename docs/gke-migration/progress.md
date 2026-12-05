# GKE migration — engineering progress

**Status:** Phase 2 GKE development deployment **deployed and verified**. Production readiness is not claimed.
**Last updated:** 2026-11-28

## Environment

| Item                | Value                                                                                                  |
| ------------------- | ------------------------------------------------------------------------------------------------------ |
| Project             | `sharp-maker-516018-j7` ("Swift Drop"), number `827393111950`                                          |
| Billing             | `012FFB-8BE5B9-C5B19E`, enabled                                                                        |
| Region / zone       | `us-central1` / `us-central1-a`                                                                        |
| Cluster             | `swiftdrop-gke`, GKE Standard zonal, Kubernetes `1.35.8-gke.1796000`                                   |
| Node pool           | `default-pool`, 1 × `e2-standard-2` (2 vCPU / 8 GiB), 50 GB pd-balanced                                |
| Network             | `swiftdrop-vpc` / `swiftdrop-us-central1` `10.10.0.0/20`; pods `10.20.0.0/14`; services `10.24.0.0/20` |
| Registry            | `us-central1-docker.pkg.dev/sharp-maker-516018-j7/swiftdrop`                                           |
| Namespace / release | `swiftdrop` / `swiftdrop`                                                                              |
| Image tag           | `gke-8b7b92a`                                                                                          |
| Git                 | branch `feature/gke-production-delivery`, public GitHub repo                                           |
| Access              | private `kubectl port-forward`; no public Service, load balancer, static IP, domain or TLS             |
| Budget              | $100/month with 10 × $10 alerts (`45ff61f8-1cee-4957-a5fe-c0ff81ac0885`)                               |

## Platform

- **Argo CD** 3.6.3 (chart 10.20.0) renders `helm/swiftdrop` with
  `helm/environments/values-gke-dev.yaml`; automatic sync, prune and self-heal.
- **Istio ambient** 1.31.3 with `global.platform=gke`; all `swiftdrop` pods are
  HBONE workloads with SPIFFE identities (`ztunnel-config certificates`).
- **External Secrets Operator** 2.15.0 + Secret Manager; the `swiftdrop-secrets`
  Secret is generated from `swiftdrop-gke-env` and never stored in Git.
- **Data**: a dedicated Neon branch (`gke-dev`) with its own `swiftdrop_gke`
  database and `swiftdrop-gke-proofs` bucket; RabbitMQ 4.1 and Mailpit remain
  in-cluster on `standard-rwo`. PostgreSQL and proofs survive cluster teardown.
- **Egress**: default-deny with cluster DNS, internal CIDRs, kube-system,
  istio-system; HTTPS for identity, merchant, webhook-worker, AI and parcel;
  SMTP 587 for the three senders; PostgreSQL 5432 for every DB client and the
  migration Job.
- **Migrations**: pre-sync release step (`scripts/gke/migrate.sh`) because a
  PostSync hook cannot run before `parcel` readiness on a fresh schema.

## Completed

1. Re-verified the local k3d deployment after restarting the stopped cluster:
   50/21/19 checks + Helm test.
2. Reconciled stale Kubernetes documentation and committed Phase 1/2 work in
   small commits on a feature branch.
3. Added egress policies and fixed ambient/egress interactions.
4. Added the deployable GKE development overlay, ExternalSecret, ambient
   namespace, cross-compiled amd64 image build and GKE automation.
5. Enabled APIs, created VPC/subnet, least-privilege node/ESO identities,
   Artifact Registry, Secret Manager secret, budget and GKE cluster.
6. Installed Istio ambient, ESO, Argo CD; delivered the app via GitOps.
7. Verified GKE: 21/21 smoke, 19/19 workflow, HBONE mTLS, egress allow/deny,
   pod/DB/broker recovery, persistence, Argo CD sync + Git revert delivery.
8. 15-minute stability observation passed (91 iterations, zero failures,
   restarts, OOMs, pressure or warning events).

## Pending

- Record the 15-minute stability result and reset bootstrapping restart counts.
- Final GKE regression after restart reset.
- Final cost/inventory reconciliation and cleanup rehearsal (not executed against
  the live deployment).
- Update README/AGENTS and the GKE guide with the deployed state.
- Final adversarial review and acceptance ledger.

## Next action

Read `test-results.md`; if the stability result is clean, delete the application
pods once to reset the probe-bootstrapping restart counts, re-run
`make gke-test`, and finalize `final-report.md`.
