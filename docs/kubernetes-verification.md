# Kubernetes verification evidence

Every result in this document comes from commands executed against the local
cluster. Anything not executed is explicitly marked as not verified.

- Date: 2026-11-26
- Host: Apple M2, 8 GiB RAM, macOS; Docker Desktop VM 3.825 GiB / 8 CPUs
- Cluster: k3d `swiftdrop`, node `k3d-swiftdrop-server-0`
- Kubernetes: k3s `v1.35.10+k3s1` (stable APIs, no deprecated resources)
- Tooling: k3d 5.9.0, Helm 4.3.2, kubectl 1.37.2, kubeconform 0.8.0
- Namespace/release: `swiftdrop`; registry `k3d-swiftdrop-registry.localhost:5001`
- Image tag: immutable `dev-32778cc` (git short SHA)

## 1. Gate results

| Gate                          | Result          | Evidence                                                                                                                                                                                                                                                                |
| ----------------------------- | --------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| A — Infrastructure            | PASSED          | Node Ready; coredns/traefik/metrics-server/local-path Available; local-path StorageClass; registry push/pull; PVCs Bound; kubectl API                                                                                                                                   |
| B — Kubernetes and Helm       | PASSED          | `helm lint` local + GKE; `helm template` local (49 resources) + GKE (39); JSON Schema validation; kubeconform strict 49/49 and 39/39; server-side dry-run; install plus 25 revisions including a verified rollback; repeated deploy idempotent except the migration Job |
| C — Workload health           | PASSED          | 11 Deployments, 2 StatefulSets, migration Job Complete; every container Ready; zero unexplained restarts after stabilisation; probes verified                                                                                                                           |
| D — Networking                | PASSED          | 13 Services with EndpointSlices; in-cluster DNS; gateway→identity; DB and broker connectivity (no cache component — N/A); Ingress→gateway; WebSocket 101; `/internal` blocked; NetworkPolicy allow and deny both verified                                               |
| E — Application functionality | PASSED          | 50 verify checks, 21 smoke checks, 19 workflow checks, `helm test`; auth/authz; outbox→RabbitMQ→email; migrations; PVC persistence                                                                                                                                      |
| F — Reliability               | PASSED          | Pod recreation, broker restart, database restart, SIGTERM exit 0, rolling update with zero failed requests, scaling, repeated deploy, Helm rollback                                                                                                                     |
| G — Resource efficiency       | PASSED          | Node usage ~1.79 GiB of 3.86 GiB; requests 660m CPU / 1156Mi; no OOMKilled; no node pressure; the 8 GiB host is swap-heavy (see §4)                                                                                                                                     |
| H — Security                  | PASSED          | Restricted PSA enforced; non-root, no privilege escalation, no hostPath, no API token, default-deny ingress; no committed secrets                                                                                                                                       |
| I — GKE readiness             | PASSED (static) | GKE overlay lint/template/kubeconform; cloud runtime explicitly NOT verified                                                                                                                                                                                            |
| J — Maintainability           | PASSED          | Chart, overlays, scripts, Make targets, docs, runbook, resource report, failure analysis, adversarial review                                                                                                                                                            |

## 2. Commands and results

```text
$ helm lint helm/swiftdrop -f helm/environments/values-local.yaml -f helm/environments/values-validation.yaml
1 chart(s) linted, 0 chart(s) failed

$ helm lint helm/swiftdrop -f helm/environments/values-gke.yaml
1 chart(s) linted, 0 chart(s) failed

$ make k8s-validate
gateway parity OK (50 location blocks)
Summary: 49 resources found parsing stdin - Valid: 49, Invalid: 0, Errors: 0, Skipped: 0
Summary: 39 resources found parsing stdin - Valid: 39, Invalid: 0, Errors: 0, Skipped: 0

$ make k8s-dry-run
server-side dry-run passed

$ ./scripts/k8s/verify.sh
50 checks, 0 failure(s)

$ ./scripts/k8s/smoke.sh
21 checks, 0 failure(s)

$ ./scripts/k8s/smoke-workflow.sh
19 checks, 0 failure(s)

$ ./scripts/k8s/resilience.sh
17 checks, 0 failure(s)

$ helm -n swiftdrop history swiftdrop | tail -2
24  ...  superseded  swiftdrop-0.1.0  Upgrade complete
25  ...  deployed    swiftdrop-0.1.0  Upgrade complete

$ helm test swiftdrop -n swiftdrop --logs
Phase: Succeeded
{"status":"ok"}swiftdrop gateway smoke test passed
```

Workload state after stabilisation:

```text
NAME                                             READY   STATUS      RESTARTS
swiftdrop-ai-assistant-...                       1/1     Running     0
swiftdrop-gateway-...                            1/1     Running     0
swiftdrop-identity-...                           1/1     Running     0
swiftdrop-mailpit-...                            1/1     Running     0
swiftdrop-merchant-...                           1/1     Running     0
swiftdrop-migration Job                          Completed   0
swiftdrop-notification-worker-...                1/1     Running     0
swiftdrop-parcel-...                             1/1     Running     0
swiftdrop-postgres-0                             1/1     Running     0
swiftdrop-pricing-...                            1/1     Running     0
swiftdrop-rabbitmq-0                             1/1     Running     0
swiftdrop-realtime-...                           1/1     Running     0
swiftdrop-web-...                                1/1     Running     0
swiftdrop-webhook-worker-...                     1/1     Running     0
```

## 3. Functional coverage

The smoke suite exercises real HTTP through the ingress and gateway:

- gateway health, web UI render, public zones, pricing estimate;
- customer login, `/users/me` ownership scoping;
- parcel creation (201, real quote), list, detail, PDF receipt, public tracking;
- ADMIN login, daily report, notification log;
- COURIER login and delivery list;
- AI assistant chat (deterministic `mock` provider);
- WebSocket `/ws` upgrade and ping round-trip;
- asynchronous parcel email: PostgreSQL outbox → relay → RabbitMQ →
  notification worker → SMTP → Mailpit.

The workflow suite adds the operational path:

- customer creates a parcel;
- dispatcher lists couriers/workload and assigns the seeded courier;
- courier uploads a pickup photo, parcel becomes `IN_TRANSIT`;
- courier sets `OUT_FOR_DELIVERY`;
- courier uploads a delivery photo with recipient name, parcel becomes
  `DELIVERED`;
- customer and public tracking read the final state;
- the delivery proof photo is read back from the persistent volume;
- a merchant order is created with the merchant API key, resolved through the
  unassigned queue, assigned, picked up, marked out for delivery and delivered;
- the merchant order snapshot reaches `DELIVERED` through `merchant.sync.queue`
  with a five-entry timeline (CREATED, PICKED_UP, IN_TRANSIT, OUT_FOR_DELIVERY,
  DELIVERED).

The resilience suite verifies:

- deleting `web` and `parcel` pods and recovery;
- SIGTERM graceful shutdown (container exit code 0);
- RabbitMQ pod restart, consumers reconnect, all six durable queues have
  consumers;
- PostgreSQL pod restart, data survives (parcel count unchanged), services
  reconnect;
- scaling `web` to 2 replicas and back;
- rolling configuration update with zero non-200 gateway responses;
- restoring the committed configuration.

## 4. Resource measurements

Node allocatable: 3,856,692 Ki memory, 8 CPUs. Resource requests: 660m CPU (8%),
1156Mi memory (30%). Limits: 4300m CPU (53%), 3466Mi memory (92%) — limits are
ceilings and the measured usage is well below them.

Measured steady state (idle traffic before the stability window):

| Workload            | CPU        | Memory       |
| ------------------- | ---------- | ------------ |
| k3d node total      | ~546m (6%) | 1763Mi (46%) |
| rabbitmq            | 122m       | 103Mi        |
| postgres            | 18m        | 76Mi         |
| web                 | 15m        | 56Mi         |
| mailpit             | 2m         | 25Mi         |
| ai-assistant        | 2m         | 15Mi         |
| identity            | 22m        | 13Mi         |
| notification-worker | 3m         | 13Mi         |
| parcel              | 4m         | 11Mi         |
| realtime            | 4m         | 10Mi         |
| pricing             | 2m         | 9Mi          |
| merchant            | 2m         | 8Mi          |
| gateway             | 1m         | 7Mi          |
| webhook-worker      | 2m         | 5Mi          |

The remaining ~1.4 GiB of node usage is the k3s control plane, CoreDNS,
Traefik, metrics-server, local-path provisioner and container runtime. Per-pod
sums are ~360Mi; Kubernetes overhead dominates, which is expected on a
single-node development cluster.

Budget: the task assumed a 16 GiB laptop and a 4–6 GiB Kubernetes budget. The
available host has 8 GiB and Docker Desktop provides a 3.825 GiB VM, so the
revised budget is ≤3.2 GiB of VM usage and ≤6.5 GiB host usage. Measured
Kubernetes usage is ~1.79 GiB (47% of the VM). No OOMKilled events and no node
pressure were observed. The 8 GiB host itself is undersized relative to the
16 GiB assumption: macOS reported 33% free memory and active swap at the end of
the run (host-level pressure from the full desktop environment plus the fixed
3.8 GiB VM, not from Kubernetes exceeding its target). A 16 GiB host removes
that constraint.

## 5. Stability observation

Traffic (health, web, zones, estimate, tracking every 5 s; AI every 60 s;
`kubectl top` sampling every 60 s) ran for 15 minutes (900 s, 175 iterations)
against the final configuration. Result from `make k8s-stability`:

```text
iterations:        175
failed requests:   0
restart delta:     0
OOMKilled:         0
node pressure:     0
new warnings:      0
node memory:       1768Mi -> 1791Mi
```

- ~714 HTTP requests (health, web, zones, estimate, tracking) and 14 AI requests
  all completed successfully; the public tracking endpoint's 30/min limit was
  respected.
- No container restarted, no OOMKilled event, no Kubernetes warning event, no
  memory/disk/PID pressure.
- Node memory grew by 23 MiB over 15 minutes and then flattened; per-pod memory
  stayed in the range shown above.
- The metrics-server reports ~1 core (12% of 8) while the node reports 98% idle
  internally; Docker Desktop's CPU accounting is conservative.

## 6. Failure analysis and remediation

All problems below were encountered during the migration and fixed; each fix was
re-verified by the suites above.

| #   | Symptom                                                                            | Root cause                                                                    | Fix                                                                                        |
| --- | ---------------------------------------------------------------------------------- | ----------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------ |
| 1   | RabbitMQ CrashLoop `deprecated environment variables detected`                     | RabbitMQ 4.1 rejects `RABBITMQ_VM_MEMORY_HIGH_WATERMARK`                      | Watermark moved to a mounted `20-memory.conf`                                              |
| 2   | RabbitMQ CrashLoop `cannot_log_to_file ... erofs`                                  | Read-only root filesystem, no writable `/var/log/rabbitmq`                    | Added emptyDir mounts for logs, run and tmp                                                |
| 3   | Old RabbitMQ pod kept failing after the fix                                        | StatefulSet did not replace an unhealthy pod promptly                         | Deleted the pod so the new revision started                                                |
| 4   | identity/pricing/parcel/merchant/realtime/notification crash-looped on first start | Compose `depends_on` ordering has no Kubernetes equivalent                    | Bounded init-container waits for PostgreSQL/RabbitMQ, plus app reconnects                  |
| 5   | Migration Job init hung                                                            | PostgreSQL NetworkPolicy did not allow the `migrations` component             | Added `migrations` to the PostgreSQL allow list                                            |
| 6   | Gateway 502 for every backend                                                      | nginx resolver does not apply `resolv.conf` search domains                    | Fully-qualified `<service>.<namespace>.svc.cluster.local` upstreams with 10 s DNS validity |
| 7   | Parcel crash `secure object storage directory: chmod ... operation not permitted`  | PVC mounted at the leaf; root-owned directory cannot be chmodded by uid 100   | Mount the volume at `/home/app` (Compose parity) and let the app own `proofs/`             |
| 8   | Realtime crash                                                                     | `REALTIME_ALLOWED_ORIGINS` was a URL; the service accepts host/host:port only | Corrected the local overlay                                                                |
| 9   | Notification worker crash                                                          | `SMTP_PASSWORD` set without `SMTP_USER` (Mailpit needs neither)               | Local secret generator no longer copies `.env` SMTP credentials                            |
| 10  | Parcel crash on `PROOF_MAX_SIZE_BYTES`                                             | Helm/YAML rendered `5242880` as `5.24288e+06`                                 | Quoted numeric config values                                                               |
| 11  | Merchant seed failed                                                               | Generated API key did not match `sdk_live_<16 hex>_<48 hex>`                  | Seed generator and self-healing validation                                                 |
| 12  | Gateway could not start in restricted Pod Security                                 | Official nginx needs root for port 80 and writable system paths               | `nginxinc/nginx-unprivileged` on port 8080 with emptyDir cache/tmp                         |
| 13  | Helm test failed on `/api/v1/pricing/zones`                                        | The route does not exist; zones are `/api/v1/zones`                           | Corrected the test path                                                                    |
| 14  | `helm upgrade` conflict after debugging                                            | `kubectl set image` took field ownership                                      | Restored the release image and let Helm own the field                                      |
| 15  | `kubectl top` list showed all pods as unhealthy                                    | Quote handling in an embedded Python check                                    | Reworked the check                                                                         |
| 16  | NetworkPolicy probe "did not become Ready"                                         | The probe pod exits immediately; Ready is the wrong condition                 | Wait for Succeeded/Failed and assert a non-zero curl exit                                  |
| 17  | Any gateway config change rolled every pod                                         | Every Deployment carried the gateway checksum                                 | Checksums are now per component (`config`/`secret` for Go, gateway config for the gateway) |
| 18  | One transient gateway failure during a rolling update                              | Terminating pod removed from endpoints concurrently with process exit         | 5 s preStop sleep + `maxUnavailable: 0`; re-test showed zero failures                      |
| 19  | Secret changes did not restart pods                                                | Env values from Secrets are read at container start                           | Added a Secret checksum annotation                                                         |
| 20  | Real cloud keys were copied into the local Secret                                  | `.env` contains Gemini/Neon credentials                                       | Local generator now only copies local-only secrets                                         |
| 21  | Resilience check reported no queue consumers after a broker restart                | It sampled once while consumers were still reconnecting                       | Bounded 90 s convergence loop; re-run passed                                               |

## 7. Security findings and controls

- Restricted Pod Security Standard enforced namespace-wide and verified by
  admission on every pod.
- Numeric non-root users; no privilege escalation; all capabilities dropped;
  `RuntimeDefault` seccomp; no hostPath; no host networking; no ServiceAccount
  token. Verified by `k8s-verify`.
- NetworkPolicies: default-deny ingress; explicit allow lists for the gateway,
  east-west service calls, PostgreSQL, RabbitMQ and Mailpit; denied traffic from
  an unrelated namespace verified.
- Internal APIs are not routed (`/internal` and `/api/v1/internal` return 404 at
  the gateway). Only the gateway is exposed; RabbitMQ management, Mailpit and
  PostgreSQL require port-forwarding.
- No plaintext secret is committed. The local Secret file is mode 600 and
  gitignored; chart defaults are empty and render fails without values; GKE uses
  an externally managed Secret.
- Tenant data exposure: proof photos are authorization-checked by Parcel; the
  workflow test confirms the customer can read their own proof.
- Remaining accepted trade-offs: egress is unrestricted (needed for SMTP, Gemini,
  merchant webhooks); the shared `INTERNAL_TOKEN` is a service-to-service
  credential; `postgres` and `rabbitmq` keep a writable root filesystem because
  their entrypoints need it (no privileged capabilities); local-path storage is
  node-local and not replicated; no image signature verification in the local
  loop.

## 8. Adversarial self-review

| Finding                                                                | Severity | Decision                                                                                                |
| ---------------------------------------------------------------------- | -------- | ------------------------------------------------------------------------------------------------------- |
| Gateway config duplicated between Compose and Kubernetes               | Medium   | Parity check in `k8s-validate`; transport differences documented                                        |
| Local secrets stored in a Helm values file and the Helm release Secret | Medium   | File is mode 600/gitignored; production uses `existingSecret`; Helm release secrets are cluster-local   |
| All-in-one PostgreSQL on local-path (no HA, no backup)                 | Medium   | Explicitly development-only; Compose already had this model; GKE guide mandates Cloud SQL               |
| RabbitMQ single node                                                   | Medium   | Development constraint; PVC persists; GKE guide discusses managed broker or in-cluster with backup      |
| Egress NetworkPolicies not implemented                                 | Low      | Documented future hardening; blocking egress would break SMTP/Gemini/webhooks                           |
| Realtime and AI state are process-local                                | Medium   | Single replica locally; documented scaling limits                                                       |
| `parcel` RWO proof volume                                              | Medium   | `Recreate` strategy, single replica; object storage for GKE                                             |
| Limits overcommit (92% of allocatable)                                 | Low      | Measured usage 46%; limits are ceilings; no OOMKilled; documented                                       |
| No TLS locally                                                         | Low      | Deliberate local HTTP; GKE managed certificate documented                                               |
| `helm test` leaves a completed pod                                     | Low      | Harmless; removed before final observation                                                              |
| Local registry has a debug-tagged parcel image                         | Low      | Not referenced by the release; local-only artifact                                                      |
| No CI job for k3d                                                      | Low      | Cluster tests require Docker-in-Docker; documented as optional; chart validation runs without a cluster |

No unresolved critical or high-severity issue remains within the local scope.

## 9. GKE status

`helm lint`, `helm template` and `kubeconform -strict` validate 39 GKE resources.
No GKE cluster or billable Google Cloud resource was created. The following are
**not verified**: ingress/GCLB, managed certificates, Cloud SQL connectivity,
managed broker, object storage, HPA/PDB under load, NetworkPolicy/Dataplane V2
interaction, Cloud Logging/Monitoring. See
[kubernetes-gke.md](kubernetes-gke.md) for the required cloud verification.

## 10. Reproduction

```sh
make k8s-prereq
make k8s-cluster-create
make k8s-images
make k8s-secrets
make k8s-deploy
make k8s-seed
make k8s-test
make k8s-resources
CONFIRM_DELETE=swiftdrop make k8s-cluster-delete
```

To repeat the full evidence set:

```sh
make k8s-validate
make k8s-dry-run
make k8s-verify
make k8s-smoke
make k8s-smoke-workflow
./scripts/k8s/resilience.sh
helm test swiftdrop -n swiftdrop --logs
```

## 11. GKE development deployment (Phase 2)

Independently verified in `us-central1-a` on GKE `1.35.8-gke.1796000`:

| Check     | Evidence                                                                                  |
| --------- | ----------------------------------------------------------------------------------------- |
| Cluster   | `swiftdrop-gke`, 1 × e2-standard-2, Ready; isolated kubeconfig                            |
| Delivery  | Argo CD `Synced/Healthy/Succeeded`; commit→sync→rollout→Git revert verified               |
| Workloads | 11 Deployments + 2 StatefulSets Ready; migration Job Complete; PVCs Bound                 |
| Secrets   | Secret Manager → ESO ExternalSecret `Ready=True`; 23 keys; no secrets in Git              |
| Mesh      | Istio ambient 1.31.3; all pods HBONE; SPIFFE certificates valid                           |
| Smoke     | 21/21, including real Gemini reply, WebSocket, external SMTP acceptance, cross-origin 403 |
| Workflow  | 19/19, including proofs from the PD and merchant sync to DELIVERED                        |
| Egress    | web→internet blocked; merchant→internet and Gemini allowed                                |
| Recovery  | pod recreation, SIGTERM exit 0, RabbitMQ/PostgreSQL restart, data 9→9                     |
| Scaling   | web 1→2→1; gateway 200                                                                    |
| Exposure  | no public application Service/LB; private port-forward only                               |
| Budget    | $100/month with 10 × $10 alerts                                                           |

GKE engineering state, costs, audit and teardown: [`gke-migration/`](gke-migration/).
