# SwiftDrop Kubernetes Migration — Final Engineering State

> Status: **local migration complete and verified; GKE development deployment
> deployed and verified in us-central1-a; production readiness not claimed.** This file is the persistent state for resuming the work.
> Evidence: [kubernetes-verification.md](kubernetes-verification.md).
> Runbook/architecture: [kubernetes.md](kubernetes.md).
> GKE: [kubernetes-gke.md](kubernetes-gke.md).

## 1. Outcome

The full SwiftDrop stack runs on a local k3d cluster through a Helm umbrella chart
plus a reusable library chart, with PostgreSQL, RabbitMQ and Mailpit, the nginx
gateway contract, restricted Pod Security, NetworkPolicies, persistent proof
storage and a migration Job. Compose remains untouched and is still the default
development stack.

Verified outcome (all executed):

- 50/50 cluster/network/security acceptance checks
- 21/21 HTTP + asynchronous-email smoke checks
- 19/19 customer → dispatch → pickup → delivery workflow checks with photo proofs
- 17/17 resilience checks (pod/dependency restarts, SIGTERM, scaling, rolling update)
- `helm test` succeeded
- 15-minute stability observation: 175 iterations, 0 failed requests, 0 restarts, 0 OOMKilled, 0 warning events, node memory 1768→1791Mi
- helm lint/template, JSON Schema, kubeconform strict (49 local + 39 GKE),
  server-side dry-run, repeated idempotent upgrades

## 2. Environment

| Item                | Value                                   |
| ------------------- | --------------------------------------- |
| Host                | macOS, Apple M2, **8 GiB RAM**          |
| Docker Desktop VM   | **3.825 GiB RAM**, 8 CPUs               |
| k3d                 | 5.9.0                                   |
| Kubernetes          | k3s `v1.35.10+k3s1`                     |
| Helm                | 4.3.2                                   |
| kubectl             | 1.37.2                                  |
| kubeconform         | 0.8.0                                   |
| Namespace / release | `swiftdrop` / `swiftdrop`               |
| Registry            | `k3d-swiftdrop-registry.localhost:5001` |
| Image tag           | `dev-32778cc` (immutable git short SHA) |
| Git baseline        | `main` @ `32778cc` + this change set    |

The original task assumed a 16 GiB laptop with a 4–6 GiB Kubernetes budget. The
actual host has 8 GiB and Docker provides 3.825 GiB, so the revised budget is
≤3.2 GiB of VM usage and ≤6.5 GiB host usage. Measured Kubernetes usage is
**~1.8 GiB (46–47% of the VM)** with no OOMKilled events or node pressure.

## 3. Delivered components

```
helm/swiftdrop/                  umbrella chart (Chart.yaml, Chart.lock,
                                 values.yaml, values.schema.json, files/nginx.conf,
                                 templates/*, tests/test-connection.yaml)
helm/swiftdrop-library/          shared workload/service/env/probe/label templates
helm/environments/               values-local.yaml, values-gke.yaml,
                                 values-validation.yaml
infra/k3d/cluster.yaml           declarative cluster (pinned k3s image, ports,
                                 registry use, eviction thresholds)
infra/kubernetes/namespace.yaml  namespace + restricted Pod Security labels
infra/docker/migrations.Dockerfile  immutable migration image
scripts/k8s/                     cluster, images, secrets, deploy, seed, verify,
                                 smoke, workflow, resilience, resources, status,
                                 gateway parity, cluster delete
docs/kubernetes.md               architecture, operations, troubleshooting runbook
docs/kubernetes-gke.md           GKE guide and unverified cloud items
docs/kubernetes-verification.md  acceptance evidence and failure analysis
```

## 4. Acceptance ledger

| Gate                          | Status              | Key evidence                                                                 |
| ----------------------------- | ------------------- | ---------------------------------------------------------------------------- |
| A — Infrastructure            | **PASSED**          | Node Ready; core add-ons Available; DNS; registry; PVCs Bound                |
| B — Kubernetes and Helm       | **PASSED**          | lint/template/schema/kubeconform/dry-run/install/25 revisions incl. rollback |
| C — Workload health           | **PASSED**          | all Ready, Job Complete, zero restarts after stabilisation                   |
| D — Networking                | **PASSED**          | EndpointSlices, DNS, east-west, DB/broker, Ingress, WS, netpol allow+deny    |
| E — Application functionality | **PASSED**          | 50 + 21 + 19 checks, async email, migrations, PVC persistence                |
| F — Reliability               | **PASSED**          | recreation, broker/DB restart, SIGTERM exit 0, rolling update, scaling       |
| G — Resource efficiency       | **PASSED**          | ~1.8 GiB node usage, requests 660m/1156Mi, no OOM/pressure                   |
| H — Security                  | **PASSED**          | restricted PSA, non-root, no hostPath/token, default-deny ingress            |
| I — GKE readiness             | **PASSED (static)** | 39 resources lint/template/kubeconform; cloud runtime NOT verified           |
| J — Maintainability           | **PASSED**          | scripts, Make targets, docs, parity check, this ledger                       |

## 5. Decisions (unchanged from discovery, now validated)

- **D1 Umbrella + library chart.** One release for all components; shared
  workload templates avoid YAML duplication.
- **D2 Keep the application nginx gateway.** It owns prefix stripping, internal
  route blocking, CSP/security headers, the proof body limit and WebSocket
  upgrade; Traefik provides only the Ingress. A parity script prevents drift from
  the Compose gateway.
- **D3 Probes:** startup/liveness `/health`, readiness `/ready`.
- **D4 Migrations:** immutable image, Helm post-install/post-upgrade Job,
  `before-hook-creation`; the release waits for it.
- **D5 Proofs:** RWO PVC at `/home/app` + `Recreate` locally; object storage and
  replicas > 1 on GKE.
- **D6 Secrets:** Helm renders a Secret only from a gitignored values file;
  production uses an existing Secret. Cloud keys are never copied locally.
- **D7 No Prometheus/Grafana/Loki locally.** `/metrics`, `kubectl top`, events.
- **D8 AI provider `mock` locally**; Gemini is a values/secret change.

## 6. Failure log

| #   | Symptom                                              | Root cause                                        | Fix                                                           | Re-verified |
| --- | ---------------------------------------------------- | ------------------------------------------------- | ------------------------------------------------------------- | ----------- |
| 1   | RabbitMQ `deprecated environment variables detected` | RabbitMQ 4.1 rejects the legacy watermark env var | Mounted `20-memory.conf`                                      | Yes         |
| 2   | RabbitMQ `cannot_log_to_file ... erofs`              | Read-only root filesystem                         | emptyDir for `/var/log/rabbitmq`, `/var/run/rabbitmq`, `/tmp` | Yes         |
| 3   | Crash-loops after a bad RabbitMQ revision            | StatefulSet kept the unhealthy pod                | Deleted the pod; documented                                   | Yes         |
| 4   | Go services crashed on cold DB/broker                | `depends_on` has no Kubernetes equivalent         | Bounded init waits + app reconnects                           | Yes         |
| 5   | Migration Job init hung                              | PostgreSQL NetworkPolicy omitted `migrations`     | Added allow rule                                              | Yes         |
| 6   | Gateway 502                                          | nginx resolver ignores search domains             | FQDN Service upstreams, 10 s DNS validity                     | Yes         |
| 7   | Parcel `chmod ... operation not permitted`           | PVC mounted at leaf, root-owned                   | Mount at `/home/app` (Compose parity)                         | Yes         |
| 8   | Realtime crash                                       | Origin value was a URL, not host:port             | Corrected overlay                                             | Yes         |
| 9   | Notification worker crash                            | SMTP password without user                        | Local secret no longer copies `.env` SMTP creds               | Yes         |
| 10  | Parcel config rejected `5.24288e+06`                 | YAML float rendered in scientific notation        | Quoted numeric values                                         | Yes         |
| 11  | Merchant seed rejected API key                       | Wrong key format                                  | `sdk_live_<16hex>_<48hex>` + self-heal                        | Yes         |
| 12  | Gateway failed under restricted PSA                  | Official nginx needs root/port 80                 | nginx-unprivileged, port 8080                                 | Yes         |
| 13  | Helm test 404 on pricing                             | Wrong path                                        | `/api/v1/zones`                                               | Yes         |
| 14  | Helm upgrade field conflict                          | `kubectl set image` ownership                     | Restored release image                                        | Yes         |
| 15  | Pod-health check false failure                       | Python printed a newline for an empty result      | Emit only when there are problems                             | Yes         |
| 16  | NetworkPolicy probe "not Ready"                      | Probe pod exits immediately                       | Wait for Succeeded/Failed + exit code                         | Yes         |
| 17  | Every deploy rolled all pods                         | Shared gateway checksum on all Deployments        | Per-component checksums                                       | Yes         |
| 18  | 1 failed request during rollout                      | Terminating pod raced endpoint removal            | 5 s preStop + `maxUnavailable: 0`                             | Yes         |
| 19  | Secret changes did not roll pods                     | Env from Secret read at container start           | Secret checksum annotation                                    | Yes         |
| 20  | Local Secret contained cloud keys                    | `.env` holds real Gemini/Neon credentials         | Local generator only copies local-only keys                   | Yes         |

## 7. Resource measurements

- Node allocatable: 3,856,692 Ki (~3.86 GiB), 8 CPUs.
- Requests: 660m CPU (8%), 1156Mi memory (30%).
- Limits: 4300m CPU (53%), 3466Mi memory (92%) — ceilings, not reservations.
- Measured under traffic: ~1.79 GiB node memory (46–47%); node reports ~1 core (12% of 8) while internally 98% idle.
- Largest workloads: RabbitMQ ~103–143Mi, PostgreSQL ~70–76Mi, web ~55Mi; all Go
  services 5–15Mi each; gateway 7Mi.
- Per-pod sums are ~360Mi; the remaining ~1.4 GiB is k3s/CoreDNS/Traefik/
  metrics-server/local-path/runtime overhead.
- No OOMKilled events, no node memory/disk pressure, no CPU throttling observed.

## 8. Security summary

- Namespace enforces `restricted` Pod Security; verified by admission.
- All containers: numeric non-root, no privilege escalation, drop ALL, seccomp
  RuntimeDefault, no service-account token, no hostPath.
- Default-deny ingress + explicit allows; denied cross-namespace traffic verified.
- Only the gateway is exposed (port 8080 via ingress). Management UIs/DB require
  port-forwarding. `/internal` is blocked.
- No committed secret; local secret file mode 600/gitignored; production uses an
  external Secret.
- Accepted trade-offs: unrestricted egress, shared `INTERNAL_TOKEN`, writable
  root filesystem on PostgreSQL/RabbitMQ, node-local storage, no local TLS.
- No unresolved critical/high finding in scope.

## 9. Remaining risks

1. GKE is not deployed; cloud ingress, managed certificates, Cloud SQL, broker,
   object storage, HPA and monitoring still require authorized verification.
2. `parcel` is single-replica locally because of the RWO proof PVC.
3. Realtime and AI state are process-local; scaling them needs shared state/fan-out.
4. Local PostgreSQL/RabbitMQ have no HA/backup; Cloud SQL and a managed broker are
   the production path.
5. Egress NetworkPolicies are not implemented (SMTP, Gemini, merchant webhooks).
6. The local Docker VM is 3.8 GiB and the host is 8 GiB (the brief assumed 16 GiB).
   macOS swap is active under the full desktop environment; more replicas or a
   monitoring stack would exceed the VM. A 16 GiB host removes that constraint.
7. No k3d job in CI (requires Docker-in-Docker); chart validation runs without a
   cluster via `make k8s-validate`.
8. The diagnostic `parcel:debug` tag remains in the local registry (deletion is
   disabled); the release never references it.

## 10. GKE development deployment (Phase 2)

- GKE Standard zonal `swiftdrop-gke`, us-central1-a, 1.35.8, one e2-standard-2.
- In-cluster PostgreSQL/RabbitMQ/Mailpit, proof PVC, no Cloud SQL/managed broker.
- Secret Manager + External Secrets, Istio ambient mTLS, Argo CD GitOps, private
  port-forward, egress allow-list.
- Verified: 21/21 smoke (real Gemini), 19/19 workflow, Argo CD sync + Git revert,
  HBONE/SPIFFE, egress deny/allow, pod/DB/broker recovery, persistence, scaling.
- Cost ~$58/month with a $100 budget and $10-step alerts; no LB/NAT/static IP.
- Teardown: `CONFIRM_DELETE=swiftdrop-gke make gke-cleanup`; audit:
  `make gke-audit`.
- Full state: `docs/gke-migration/`.

## 11. Resume / next actions

If continuing:

1. Recreate the environment from a clean checkout with the commands in
   `docs/kubernetes.md` §4.
2. Run `make k8s-validate`, `make k8s-dry-run`, `make k8s-test`.
3. For GKE: obtain authorization, follow `docs/kubernetes-gke.md`, then replace
   the "NOT verified" list in `docs/kubernetes-verification.md` §9 with actual
   cloud evidence. Do not mark GKE verified before that.
4. For multi-replica work: move proof storage to object storage, externalise AI/
   realtime state, add egress policies, and add topology spread constraints.
