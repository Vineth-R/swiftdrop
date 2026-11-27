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
expired).

## GKE runtime

| Check               | Result                                                                                                                                                                                                               |
| ------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Argo CD             | Synced / Healthy; `operationState` Succeeded                                                                                                                                                                         |
| Smoke               | **21/21** (gateway, web, pricing, cross-origin 403, auth, parcel create/list/detail/receipt/tracking, admin report/notification log, courier list, **real Gemini reply 160 chars**, WebSocket 101, email in Mailpit) |
| Workflow            | **19/19** (customer create, dispatch, pickup proof, out-for-delivery, delivery proof, public tracking, proof photo from PD, merchant API-key order, merchant sync to DELIVERED, 5-entry timeline)                    |
| Istio ambient       | all `swiftdrop` workloads HBONE; SPIFFE leaf certificates valid; namespace redirection `enabled`                                                                                                                     |
| Egress              | web → `https://example.com` blocked (TimeoutError); merchant → 200; AI Gemini worked                                                                                                                                 |
| Secret Manager      | ExternalSecret `Ready=True`; Kubernetes Secret has 15 keys; no values in Git                                                                                                                                         |
| Persistence         | parcel pod recreated with same proof PVC; PostgreSQL data survived (9 → 9 parcels)                                                                                                                                   |
| RabbitMQ restart    | pod recovered; all six durable queues had a consumer                                                                                                                                                                 |
| PostgreSQL restart  | pod recovered; all DB-backed deployments ready                                                                                                                                                                       |
| Graceful shutdown   | webhook-worker SIGTERM exit code 0                                                                                                                                                                                   |
| Scaling             | web 1→2→1, gateway 200 at 2 replicas                                                                                                                                                                                 |
| Argo CD delivery    | debug-log commit rolled out and appeared in logs; revert commit restored `info`; Synced/Healthy                                                                                                                      |
| Public exposure     | no LoadBalancer/NodePort application Service                                                                                                                                                                         |
| Resource use        | node ~3.1 GiB / 8 GiB, ~0.9 core; app pods small; RabbitMQ ~150 MiB peak                                                                                                                                             |
| 15-minute stability | **IN PROGRESS / record below**                                                                                                                                                                                       |

## Not executed

- Webhook delivery to an external HTTPS sink (webhook-worker consumer is running
  and internal attempts are configured; no external sink was approved).
- Public HTTPS/domain/load balancer (private access was chosen).
- Cloud SQL/managed broker/object storage (out of scope).
- Production HA/failover/backup restore.

## Container image scanning

Artifact Analysis scanned the custom images. The first build reported HIGH OpenSSL
CVEs from the Alpine runtime (`3.5.9-r0`, fixed in r1/r2). Runtime Dockerfiles were
changed to `apk upgrade` (and the migration image rebuilt on current Alpine), then
images are rebuilt and rescanned. Third-party images (PostgreSQL, RabbitMQ,
Mailpit, nginx) are official pinned images and are not scanned by this project's
Artifact Analysis repository.
