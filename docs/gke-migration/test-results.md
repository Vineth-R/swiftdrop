# Test results

## Local k3d (independent re-verification after restarting the stopped cluster)

| Suite                     | Result                                                           |
| ------------------------- | ---------------------------------------------------------------- |
| `make k8s-test`           | 50/50 verify, 21/21 smoke, 19/19 workflow, Helm test Succeeded   |
| Resilience (recorded run) | 17/17                                                            |
| Prior 15-minute stability | 175 iterations, 0 failed requests, 0 restarts, 0 OOM, 0 warnings |

The cluster was stopped when Phase 2 began (server 0/1, registry exited). It was
restarted without deleting volumes; PostgreSQL/RabbitMQ/proof data survived and
the suites passed after the migration Job was recreated (the previous TTL had
expired). After the shared library chart gained optional digest support, the local
suite was re-run unchanged: verify, smoke 21/21, workflow 19/19 and `helm test`
Succeeded, so the chart change is backward compatible.

## GKE runtime

| Check               | Result                                                                                                                                                                                                                           |
| ------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Argo CD             | Synced / Healthy; `operationState` Succeeded                                                                                                                                                                                     |
| Smoke               | **21/21** (gateway, web, pricing, cross-origin 403, auth, parcel create/list/detail/receipt/tracking, admin report/notification log, courier list, **real Gemini reply 160 chars**, WebSocket 101, **external SMTP acceptance**) |
| Workflow            | **19/19** (customer create, dispatch, pickup proof, out-for-delivery, delivery proof, public tracking, proof photo from Neon Object Storage, merchant API-key order, merchant sync to DELIVERED, 5-entry timeline)               |
| Istio ambient       | all `swiftdrop` workloads HBONE; SPIFFE leaf certificates valid; namespace redirection `enabled`                                                                                                                                 |
| Egress              | web → `https://example.com` blocked (TimeoutError); merchant → 200; AI Gemini worked                                                                                                                                             |
| Secret Manager      | ExternalSecret `Ready=True`; Kubernetes Secret has 24 keys; no values in Git                                                                                                                                                     |
| Persistence         | PostgreSQL and proofs moved to the Neon `gke-dev` branch/bucket; data is independent of the GKE cluster                                                                                                                          |
| RabbitMQ restart    | pod recovered; all six durable queues had a consumer                                                                                                                                                                             |
| External database   | Neon branch schema migrated; identity/pricing/parcel/merchant/notification/realtime reconnected and report Ready                                                                                                                 |
| Graceful shutdown   | webhook-worker SIGTERM exit code 0                                                                                                                                                                                               |
| Scaling             | web 1→2→1, gateway 200 at 2 replicas                                                                                                                                                                                             |
| Argo CD delivery    | debug-log commit rolled out and appeared in logs; revert commit restored `info`; Synced/Healthy                                                                                                                                  |
| Public exposure     | no LoadBalancer/NodePort application Service                                                                                                                                                                                     |
| Resource use        | node ~3.1 GiB / 8 GiB, ~0.9 core; app pods small; RabbitMQ ~150 MiB peak                                                                                                                                                         |
| 15-minute stability | **PASSED**: 91 iterations, 0 failed requests, 0 restarts, 0 OOM, 0 pressure, 0 new warnings; node memory 3093→2757 MiB                                                                                                           |
| Final regression    | `make gke-test` after the final image rollout: verify 0 failures, smoke **21/21**, workflow **19/19**                                                                                                                            |
| Pod restarts        | 13 application/data pods Ready with **0 restarts**                                                                                                                                                                               |

## Not executed

- Webhook delivery to an external HTTPS sink (webhook-worker consumer is running
  and internal attempts are configured; no external sink was approved).
- Public HTTPS/domain/load balancer (private access was chosen).
- Cloud SQL/managed broker/object storage (out of scope).
- Production HA/failover/backup restore.
- `govulncheck` locally (the tool is not installed in this workspace); the CI
  security job remains the gate for Go dependency vulnerabilities.

## Container image scanning

Artifact Analysis scans every first-party image pushed to Artifact Registry.

| Tag           | identity         | web              | migrations   |
| ------------- | ---------------- | ---------------- | ------------ |
| `gke-3ab4490` | 8 HIGH (OpenSSL) | 6 HIGH (OpenSSL) | 126 findings |
| `gke-8b7b92a` | **0**            | **0**            | **0**        |

The runtime Dockerfiles run `apk upgrade` before copying the binary, so the Alpine
OpenSSL/zlib fixes (`3.5.9-r2`, `zlib 1.4-r0`) are present. The migration image no
longer copies the upstream `migrate` binary: golang-migrate v4.20.1 is compiled in
the image with the repository's Go 1.27.4 toolchain, which removes the Go standard
library findings inherited from the upstream build (41 HIGH/CRITICAL in the
intermediate build, 0 in the final tag).

Third-party images are pinned by digest in the GKE overlay and scanned locally
with Trivy (HIGH/CRITICAL, all with published fixes except where noted):

| Image (digest-pinned)                     | OS packages | Embedded Go binary | Note                                               |
| ----------------------------------------- | ----------- | ------------------ | -------------------------------------------------- |
| `rabbitmq:4.1-management-alpine`          | 0           | —                  | clean                                              |
| `postgres:16-alpine`                      | 7 HIGH      | 26 (1 CRITICAL)    | Alpine libxml2 and `gosu`; upstream rebuild        |
| `axllent/mailpit:v1.27`                   | 26 (2 CRIT) | 54 (1 CRIT)        | development mail sink; upgrade upstream            |
| `nginxinc/nginx-unprivileged:1.27-alpine` | 68 (3 CRIT) | —                  | oldest base (Alpine 3.21); upgrade path documented |

These are official images with fixes available in newer upstream releases. They
are not built by this repository, so the fix is a controlled version bump (and a
full re-test), not an application change. The dev environment has no public
ingress and the gateway is reachable only through `kubectl port-forward`. The CI
Trivy/SBOM gate remains the release control; production should mirror third-party
images into Artifact Registry so they are continually scanned there too.

## Neon branch and object storage switch (2026-11-28)

- Branch `gke-dev` created from production in project `proud-rice-63339713`;
  deployment uses a new `swiftdrop_gke` database, not `neondb`.
- Proof bucket `swiftdrop-gke-proofs` created on the branch; the inherited
  production bucket is not used.
- Fresh schema migrated with the release Job; the shared `public.set_updated_at`
  helper is bootstrapped idempotently before migrations.
- Re-seeded: 5 demo users, 1 approved merchant, 6 parcels, 5 pricing zones.
- Final regression after the switch: smoke **21/21**, workflow **19/19**,
  `GKE verification failures: 0`; proofs uploaded to and served from Neon
  Object Storage; Argo CD **Synced/Healthy**.
- The old in-cluster PostgreSQL and proof PVCs were removed; only the RabbitMQ
  PVC remains.
