# SwiftDrop on Kubernetes (local k3d, GKE-ready)

This document describes the local Kubernetes deployment of SwiftDrop: the
architecture, the Helm chart, how to build and deploy it, how to verify it, and
how to troubleshoot and remove it. The GKE overlay is covered in
[kubernetes-gke.md](kubernetes-gke.md); the measured acceptance evidence is in
[kubernetes-verification.md](kubernetes-verification.md).

Docker Compose remains the default local development stack and is unchanged.
Kubernetes is a second, verified deployment target.

## 1. What runs

| Component           | Kind        | Replicas | Port         | Notes                                           |
| ------------------- | ----------- | -------- | ------------ | ----------------------------------------------- |
| identity            | Deployment  | 1        | 8081         | DB, JWT, SMTP, internal token                   |
| parcel              | Deployment  | 1        | 8082         | DB, RabbitMQ, outbox relay, RWO proof PVC       |
| pricing             | Deployment  | 1        | 8083         | DB, JWT, internal token                         |
| merchant            | Deployment  | 1        | 8084         | DB, RabbitMQ sync consumer, webhooks            |
| realtime            | Deployment  | 1        | 8085         | DB, two RabbitMQ consumers, WebSocket `/ws`     |
| notification-worker | Deployment  | 1        | 8086         | DB, three consumers, SMTP, ADMIN read API       |
| ai-assistant        | Deployment  | 1        | 8087         | No DB; `mock` provider locally                  |
| webhook-worker      | Deployment  | 1        | 8088         | One consumer, no DB                             |
| web                 | Deployment  | 1        | 3000         | Next.js standalone                              |
| gateway             | Deployment  | 1        | 8080         | nginx-unprivileged; the only public entry point |
| postgres            | StatefulSet | 1        | 5432         | 2 GiB PVC, schema init                          |
| rabbitmq            | StatefulSet | 1        | 5672 / 15672 | 1 GiB PVC, management UI internal               |
| mailpit             | Deployment  | 1        | 1025 / 8025  | Development mail sink, emptyDir                 |
| migrations          | Job         | —        | —            | Helm post-install/post-upgrade hook             |

External traffic enters through a Traefik `Ingress` on k3d port **8080** →
gateway → services. The gateway keeps the production contract: `/api/v1` prefix
stripping, `/internal` blocking, CSP and security headers, the 6 MiB proof body
limit and the `/ws` WebSocket upgrade. Internal service ports are never exposed.

## 2. Chart layout and design

```
helm/
├── swiftdrop/                     # umbrella application chart
│   ├── Chart.yaml / Chart.lock
│   ├── values.yaml                # defaults, no secrets
│   ├── values.schema.json         # JSON Schema validation
│   ├── files/nginx.conf           # Kubernetes gateway contract
│   ├── charts/                    # generated library dependency (gitignored)
│   └── templates/
│       ├── _validate.tpl          # fail-fast render guards
│       ├── configmap.yaml         # non-secret shared configuration
│       ├── secret.yaml            # optional local Secret (existingSecret on GKE)
│       ├── deployments.yaml       # one Deployment + Service per component
│       ├── gateway-configmap.yaml
│       ├── postgres.yaml          # StatefulSet + Service + init ConfigMap
│       ├── rabbitmq.yaml          # StatefulSet + Service + config
│       ├── mailpit.yaml
│       ├── migration-job.yaml     # immutable migration image, Helm hook
│       ├── ingress.yaml
│       ├── networkpolicy.yaml     # default deny + explicit allows
│       ├── pdb.yaml / hpa.yaml    # GKE overlay
│       └── tests/test-connection.yaml
└── swiftdrop-library/             # local library chart (shared templates)
    └── templates/_helpers.tpl, _workload.tpl
helm/environments/
├── values-local.yaml              # k3d overlay
├── values-gke.yaml                # production-shaped GKE overlay
└── values-validation.yaml         # non-functional placeholders for lint/template
```

**Why an umbrella chart plus a library chart?** All components version and
deploy together, so one release gives atomic install/upgrade and avoids
cross-chart drift. Nine workloads share identical Deployment/Service/probe/env
boilerplate, so that boilerplate lives once in the library chart; the umbrella
chart only describes components and infrastructure. No unnecessary StatefulSets,
operators, service mesh, or observability stack are deployed.

### Key decisions

- **Probes:** startup and liveness use `/health` (process alive); readiness uses
  `/ready` (database, relay, consumers). A dependency outage therefore removes a
  pod from traffic but never restarts a healthy process.
- **Dependency ordering:** Compose's `depends_on` is replaced by bounded
  init-container waits (60 × 2 s) plus the applications' own retries. A cold
  database or broker cannot crash-loop a service indefinitely.
- **Migrations:** one immutable image (`swiftdrop/migrations:<tag>`) runs as a
  Helm post-install/post-upgrade Job. `before-hook-creation` recreates it on every
  upgrade because Job specs are immutable. The release waits for it (`--wait`).
- **Gateway:** the application nginx is kept because it owns security headers,
  prefix rewriting and WebSocket behaviour. Traefik (k3s default) provides only
  the native `Ingress`; GKE replaces it with a GCE Ingress through values.
- **Proof storage:** the local provider uses a ReadWriteOnce PVC mounted at
  `/home/app` (Compose parity). `parcel` uses `Recreate`, so two pods never share
  the volume. On GKE, object storage removes the PVC and allows replicas > 1.
- **Secrets:** Helm renders a Secret only from a gitignored values file. The
  committed defaults are empty and the render fails without them. GKE uses
  `secrets.create=false` + `existingSecret` managed by Secret Manager/External
  Secrets. Local cloud-provider keys (Gemini, storage, Google OAuth) are never
  copied into the cluster.
- **Least privilege:** no ServiceAccount token is mounted, no RBAC bindings are
  created (workloads never call the Kubernetes API), the namespace enforces the
  restricted Pod Security Standard, all images run as numeric non-root users,
  drop all capabilities, disable privilege escalation and use `RuntimeDefault`
  seccomp. NetworkPolicies default-deny ingress.
- **Images:** always pulled from the configured registry with an immutable tag
  (git SHA); `latest` is rejected by render validation. The local registry is
  `k3d-swiftdrop-registry.localhost:5001`.

## 3. Prerequisites

- macOS or Linux with Docker (Docker Desktop on macOS; the measured VM here is
  3.8 GiB RAM).
- `k3d` 5.9, `kubectl`, `helm` 4.x, Go 1.27+, Node 24+, pnpm, `kubeconform`
  (optional but used by `make k8s-validate`).
- Docker resources: the full stack fits in ~2 GiB of Kubernetes usage; a 4 GiB
  Docker VM is comfortable. The repository's measured host was an 8 GiB Apple M2
  with a 3.825 GiB Docker VM; the stack used ~1.8 GiB inside the node.
- Free host port 8080 and free Docker port 5001 (registry).

Run `make k8s-prereq` to check the toolchain and Docker.

## 4. Quick start

```sh
cp .env.example .env        # if you do not already have .env
make k8s-prereq
make k8s-cluster-create     # registry + k3d cluster + namespace
make k8s-images             # build 10 images, push to the local registry
make k8s-secrets            # generate helm/environments/values-local-secrets.yaml
make k8s-deploy             # helm upgrade --install --wait
make k8s-seed               # demo users (5), merchant, 6 parcels
make k8s-test               # verify + smoke + workflow + helm test
```

Open <http://localhost:8080>. The app is served through the ingress → nginx
gateway exactly like the Compose stack.

`make k8s-images` uses the current git short SHA as the immutable tag
(`dev-<sha>`) and builds for the host architecture. For amd64 (GKE) set
`K8S_IMAGE_PLATFORM=linux/amd64`.

### Command reference

| Command                   | Purpose                                                                   |
| ------------------------- | ------------------------------------------------------------------------- |
| `make k8s-prereq`         | Verify Docker, k3d, kubectl, Helm, Go, Node                               |
| `make k8s-cluster-create` | Create/start k3d + registry, wait for system components, apply namespace  |
| `make k8s-images`         | Build and push all application images                                     |
| `make k8s-secrets`        | Generate the gitignored local secrets values file from `.env`             |
| `make k8s-deploy`         | Install/upgrade the release and wait                                      |
| `make k8s-upgrade`        | Same as deploy, explicit upgrade path                                     |
| `make k8s-seed`           | Seed demo accounts, merchant and parcels through port-forwards            |
| `make k8s-validate`       | Gateway parity + `helm lint`/`template` (local and GKE) + kubeconform     |
| `make k8s-dry-run`        | Server-side dry-run in a temporary namespace                              |
| `make k8s-verify`         | 50 automated acceptance checks (cluster, workloads, networking, security) |
| `make k8s-smoke`          | 21 API/async checks through the public gateway                            |
| `make k8s-smoke-workflow` | 19-check customer → dispatch → pickup/delivery and merchant-sync workflow |
| `make k8s-test`           | verify + smoke + workflow + `helm test`                                   |
| `make k8s-resources`      | Measured CPU/memory and host memory                                       |
| `make k8s-status`         | Cluster, release, workload and event overview                             |
| `make k8s-logs`           | Tail application logs from all pods                                       |
| `make k8s-cluster-delete` | Delete the cluster and registry (requires `CONFIRM_DELETE=swiftdrop`)     |

Every script except `k8s-prereq` / `k8s-validate` verifies that the current
kubectl context is exactly `k3d-swiftdrop` and refuses to run anywhere else.
All commands are safe to re-run; repeated `k8s-deploy` recreates only the
migration hook Job and leaves workloads untouched.

## 5. Configuration

Defaults live in `helm/swiftdrop/values.yaml`; overlays in
`helm/environments/`. The most useful knobs:

| Value                                   | Default                  | Purpose                                               |
| --------------------------------------- | ------------------------ | ----------------------------------------------------- |
| `global.appEnv`                         | `development`            | Backend services refuse to start without it           |
| `global.image.registry` / `.tag`        | local registry / git SHA | Immutable images                                      |
| `global.frontendBaseUrl`                | `http://localhost:8080`  | Email links, CSRF origin                              |
| `global.cookie.secure`                  | `false` (local)          | Must be `true` behind HTTPS                           |
| `global.httpTrustedProxies`             | cluster + RFC1918 ranges | Forwarded-header trust                                |
| `global.logLevel`                       | `info`                   | Rolling update test toggles this                      |
| `global.storage.provider`               | `local`                  | `local`, `neon`, `minio`, `s3`                        |
| `services.<name>.replicas`              | 1                        | Scale stateless services                              |
| `services.<name>.resources`             | per service              | Measured requests/limits                              |
| `secrets.create` / `existingSecret`     | `true` / —               | Local Secret vs managed Secret                        |
| `postgres.enabled` / `rabbitmq.enabled` | `true`                   | Disable with `global.*.external` for managed services |
| `networkPolicy.enabled`                 | `true`                   | Default-deny ingress + explicit allows                |
| `ingress.className`                     | `traefik`                | `gce` on GKE                                          |
| `autoscaling.enabled`                   | `false`                  | HPA for `web`/`identity` on GKE                       |
| `podDisruptionBudget.enabled`           | `false`                  | Enabled in the GKE overlay                            |

`values.schema.json` validates the merged values (app env enum, immutable image
tags, ports, replica counts, resource shape, valid secret types). Render-time
guards in `_validate.tpl` additionally reject placeholder secrets, missing
registry/tag, absent dependencies, an empty SMTP host when Mailpit is disabled,
and a non-8080 gateway port.

### Secrets

`make k8s-secrets` writes `helm/environments/values-local-secrets.yaml`
(mode 600, gitignored) with PostgreSQL/RabbitMQ passwords, JWT access/refresh
secrets, the internal token and the webhook signing key from `.env`. Local SMTP
is unauthenticated, and Gemini/storage/OAuth keys are deliberately **not**
copied. Production uses `secrets.create=false` and an externally managed Secret
containing `DATABASE_URL`, `RABBITMQ_URL` and the same keys. Kubernetes Secrets
are API objects (base64, not encrypted at rest by default); the local cluster is
development-only, and GKE deployments should enable application-layer secret
encryption or use Secret Manager directly.

## 6. Accessing components

| Target              | How                                                                                     |
| ------------------- | --------------------------------------------------------------------------------------- |
| Web/API             | <http://localhost:8080>                                                                 |
| Mailpit UI          | `kubectl -n swiftdrop port-forward svc/swiftdrop-mailpit 8025:8025`                     |
| RabbitMQ management | `kubectl -n swiftdrop port-forward svc/swiftdrop-rabbitmq 15672:15672`                  |
| PostgreSQL          | `kubectl -n swiftdrop port-forward svc/swiftdrop-postgres 5432:5432`                    |
| Logs                | `kubectl -n swiftdrop logs deploy/swiftdrop-parcel -f`                                  |
| Metrics             | `kubectl -n swiftdrop exec deploy/swiftdrop-parcel -- wget -qO- localhost:8082/metrics` |

RabbitMQ management and Mailpit have no public route; PostgreSQL is internal.
The gateway blocks `/internal` and `/api/v1/internal` explicitly.

## 7. Operations

### Upgrade and rollback

```sh
make k8s-upgrade                  # rebuild images first with make k8s-images
helm -n swiftdrop history swiftdrop
helm -n swiftdrop rollback swiftdrop <revision> --wait
```

The chart uses `maxUnavailable: 0`, `maxSurge: 1` and a 5-second preStop sleep,
so a single-replica rollout stays request-safe (verified: zero failed gateway
requests during a rolling configuration change). `parcel` intentionally uses
`Recreate` because its proof volume is RWO and must never be mounted twice.

### Scaling

`web`, `identity`, `pricing`, `merchant`, `realtime` and the workers are
stateless and can be scaled. `parcel` can only exceed one replica when proof
storage is object-based (the GKE overlay) because the local PVC is RWO. The
realtime hub is in-process, so multiple replicas each receive a subset of queued
events; multi-replica fan-out remains future work. The local chart keeps one
replica per service to respect the laptop budget; HPA/PDB are enabled only in
the GKE overlay.

### Backup and restore (local only)

The local cluster is disposable development infrastructure, but the data inside it
is real while it runs:

```sh
# Logical PostgreSQL backup (custom format) to the host
kubectl -n swiftdrop exec swiftdrop-postgres-0 -- \
  pg_dump -U swiftdrop -Fc swiftdrop > swiftdrop-k8s.dump

# Restore into the running database (stop the writers first in a real drill)
kubectl -n swiftdrop exec -i swiftdrop-postgres-0 -- \
  pg_restore -U swiftdrop -d swiftdrop --clean --if-exists < swiftdrop-k8s.dump

# Proof files (local provider): copy them out of the parcel pod
kubectl -n swiftdrop cp <parcel-pod>:/home/app/proofs ./proofs-backup
```

The PVCs are node-local `local-path` volumes; there is no snapshot or replica.
RabbitMQ durable queue data is on its PVC and is not backed up separately.
`CONFIRM_DELETE=swiftdrop make k8s-cluster-delete` destroys all of it. Use the
repository's verified Compose backup/restore workflow for Neon-backed production
data, and Cloud SQL backups on GKE.

### Logs, metrics and events

All workloads log structured JSON to stdout; probe requests are debug-level.
Kubernetes events, `kubectl top` and the in-process Prometheus `/metrics`
endpoints are the local observability story. No Prometheus/Grafana/Loki stack is
deployed by default; GKE uses Cloud Logging/Monitoring.

## 8. Troubleshooting runbook

Start with:

```sh
make k8s-status
kubectl -n swiftdrop get pods
kubectl -n swiftdrop get events --sort-by=.lastTimestamp
kubectl -n swiftdrop describe pod <pod>
kubectl -n swiftdrop logs <pod> --previous
```

| Symptom                                                            | Likely cause                                                                  | Fix                                                                                                         |
| ------------------------------------------------------------------ | ----------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------- |
| `ImagePullBackOff` for `k3d-swiftdrop-registry.localhost:5001/...` | Tag not pushed, or registry not attached to the cluster                       | `make k8s-images`; recreate the cluster so `registries.use` is applied                                      |
| Pod stuck in `Init:0/1`                                            | Waiting for PostgreSQL/RabbitMQ, or a NetworkPolicy blocks the init container | Check the dependency pod and events; the waits are bounded at 120 s                                         |
| `CrashLoopBackOff` with `service stopped`                          | Configuration reject; errors are redacted by design                           | Compare env with `.env.example`; inspect all prior logs; the failing config key is usually in the validator |
| RabbitMQ crash `deprecated environment variables detected`         | RabbitMQ 4.1 rejects legacy `RABBITMQ_*` env vars                             | Use `rabbitmq.config` (already mounted)                                                                     |
| RabbitMQ crash `cannot_log_to_file ... erofs`                      | Read-only root with no writable `/var/log/rabbitmq`                           | The emptyDir mount is required (already configured)                                                         |
| 502 from the gateway                                               | Backend not Ready, or nginx was started before the Service existed            | Gateway uses FQDN variables + cluster DNS and re-resolves every 10 s; check backend readiness               |
| 504 / long WebSocket close                                         | Proxy read timeout                                                            | `/ws` uses 3600 s read/send timeouts                                                                        |
| Migration Job fails                                                | Database unreachable or migration error                                       | `kubectl -n swiftdrop logs job/swiftdrop-migrate`; the Job is recreated on the next upgrade                 |
| Helm upgrade `field is immutable` on the Job                       | A Job was edited or re-applied outside Helm                                   | `kubectl -n swiftdrop delete job/swiftdrop-migrate`, then upgrade                                           |
| `helm upgrade` conflict on a Deployment                            | A field was changed with `kubectl set image/edit`                             | Restore the Helm value or `kubectl set image` back to the release tag                                       |
| Namespace rejects a pod (`violates PodSecurity restricted`)        | Missing numeric `runAsUser`, seccomp, or dropped capabilities                 | Add the security context; do not relax the namespace                                                        |
| Proof upload `chmod ... operation not permitted`                   | The PVC was mounted at the leaf and is root-owned                             | Mount the volume at `/home/app` (already configured)                                                        |
| Locally generated secret leaked a cloud key                        | `.env` contained Gemini/storage credentials                                   | `make k8s-secrets` only copies local-only keys; keep it that way                                            |

## 9. Cleanup

```sh
CONFIRM_DELETE=swiftdrop make k8s-cluster-delete
```

This deletes the k3d cluster **and all persistent volumes inside it**
(PostgreSQL, RabbitMQ, proof uploads). It never touches Docker Compose volumes
or any other Kubernetes context. The local registry is deleted too.

## 10. Compose parity

`scripts/k8s/check-gateway-parity.sh` compares the `location` blocks of
`infra/nginx/default.conf` (Compose) and `helm/swiftdrop/files/nginx.conf`
(Kubernetes); `make k8s-validate` fails if a route exists in only one. The
transport details intentionally differ: the Kubernetes gateway listens on 8080
as an unprivileged user, resolves fully-qualified Service names through cluster
DNS, and restores the real client IP from `X-Forwarded-For`.
