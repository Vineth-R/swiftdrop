# Google Kubernetes Engine (GKE) readiness guide

The chart ships a production-shaped GKE overlay. It is **statically validated
only**: no Google Cloud resource has been provisioned and no GKE deployment has
been performed in this work. This document separates what is ready from what
still requires an authorized cloud deployment and verification.

- Chart: `helm/swiftdrop`
- Overlay: `helm/environments/values-gke.yaml`
- Static validation: `helm lint`, `helm template`, `kubeconform -strict`
  (39 resources valid, Kubernetes 1.35 schemas)
- Not verified on GKE: ingress/GCLB, managed certificate issuance, Cloud SQL
  connectivity, object storage, HPA behaviour, node subnet/NetworkPolicy
  interaction, Cloud Logging/Monitoring.

## 1. GKE Standard vs Autopilot

| Requirement                                | GKE Standard      | GKE Autopilot                 |
| ------------------------------------------ | ----------------- | ----------------------------- |
| Namespace-scoped Pod Security `restricted` | Yes               | Enforced; chart is compatible |
| GCE Ingress + NodePort gateway             | Yes               | Yes                           |
| HPA/PDB                                    | Yes               | Yes                           |
| Dataplane V2 / NetworkPolicy               | Enable on cluster | Enabled                       |
| Bundled PostgreSQL/RabbitMQ on PVC         | Yes               | Possible but not recommended  |
| Fine-grained node/runtime tuning           | Yes               | Limited                       |

**Recommendation: GKE Standard with Dataplane V2** for this chart. Autopilot is
plausible because every workload declares resource requests and runs restricted,
but the bundled data services and node-level tuning are better tested on
Standard. Managed data services are the production target either way.

## 2. Prerequisites

```sh
gcloud auth login
gcloud config set project YOUR_PROJECT
gcloud services enable container.googleapis.com \
  artifactregistry.googleapis.com \
  sqladmin.googleapis.com \
  secretmanager.googleapis.com \
  compute.googleapis.com

gcloud container clusters create swiftdrop \
  --region=us-central1 \
  --release-channel=regular \
  --enable-dataplane-v2 \
  --enable-ip-alias \
  --workload-pool=YOUR_PROJECT.svc.id.goog \
  --num-nodes=2 \
  --machine-type=e2-standard-4

gcloud container clusters get-credentials swiftdrop --region=us-central1
```

Pin the control-plane version to a version supported by GKE at deployment time.
The chart only uses stable APIs (apps/v1, batch/v1, networking.k8s.io/v1,
policy/v1, autoscaling/v2, v1) available since Kubernetes 1.30.

Create the namespace with the same Pod Security labels as
`infra/kubernetes/namespace.yaml`:

```sh
kubectl apply -f infra/kubernetes/namespace.yaml
```

## 3. Build and publish images (linux/amd64)

The local workflow builds host-architecture images. GKE nodes are amd64.

```sh
REGISTRY=us-central1-docker.pkg.dev/YOUR_PROJECT/swiftdrop
TAG=1.0.0   # immutable release tag

for service in identity parcel pricing merchant realtime ai-assistant \
               notification-worker webhook-worker; do
  docker buildx build --platform linux/amd64 \
    --build-arg SERVICE=$service \
    -f infra/docker/go.Dockerfile \
    -t "$REGISTRY/$service:$TAG" --push .
done

docker buildx build --platform linux/amd64 \
  -f infra/docker/web.Dockerfile -t "$REGISTRY/web:$TAG" --push .

docker buildx build --platform linux/amd64 \
  -f infra/docker/migrations.Dockerfile -t "$REGISTRY/migrations:$TAG" --push .
```

Grant the GKE node service account `roles/artifactregistry.reader` on the
repository (or use an image pull secret). Third-party images (`postgres`,
`rabbitmq`, `mailpit`, `nginxinc/nginx-unprivileged`, `busybox`,
`curlimages/curl`) are pulled from Docker Hub; mirror them into Artifact
Registry if outbound Docker Hub access is restricted, and update the relevant
`image` values.

## 4. Data services

The overlay expects **managed** dependencies:

- `global.database.external: true`, `postgres.enabled: false`
- `global.rabbitmq.external: true`, `rabbitmq.enabled: false`

`DATABASE_URL` and `RABBITMQ_URL` must be present in the existing Secret.

### Cloud SQL for PostgreSQL

```sh
gcloud sql instances create swiftdrop-pg \
  --database-version=POSTGRES_16 \
  --tier=db-custom-1-3840 \
  --region=us-central1 \
  --network=default \
  --no-assign-ip

gcloud sql databases create swiftdrop --instance=swiftdrop-pg
gcloud sql users create swiftdrop --instance=swiftdrop-pg --password='...'
```

`DATABASE_URL` example (private IP, TLS required):

```
postgres://swiftdrop:PASSWORD@10.x.x.x:5432/swiftdrop?sslmode=require
```

The migration Job runs with `APP_ENV=production` and applies the same versioned
migrations. Do not also run `make migrate` against the same database.

### RabbitMQ

Google Cloud does not currently offer a first-party managed RabbitMQ service.
Two supported options:

1. **In-cluster RabbitMQ** (same chart): set
   `global.rabbitmq.external=false`, `rabbitmq.enabled=true`, and give it a
   `StorageClass` with a Persistent Disk. This is convenient but makes you
   responsible for backup/upgrade of the broker.
2. **Managed third-party broker** (CloudAMQP or equivalent): keep
   `global.rabbitmq.external=true` and set `RABBITMQ_URL` (amqps://…). Ensure the
   cluster can reach it and that the same `swiftdrop.events` topic exchange is
   used.

### Proof storage

The application supports `local`, `neon`, `minio` and `s3` providers through
`packages/go-common/objectstore`. There is **no GCS adapter**. On GKE:

- set `global.storage.provider` to `neon` (current production provider) or any
  S3-compatible endpoint (`s3`/`minio`), and
- supply `STORAGE_ACCESS_KEY_ID` / `STORAGE_SECRET_ACCESS_KEY` through the
  Secret.

Do not use the local PVC provider on GKE with more than one replica.

## 5. Secrets (Secret Manager / External Secrets)

The chart never renders production secrets (`secrets.create=false`,
`secrets.existingSecret=swiftdrop-secrets`). Create the Secret with External
Secrets Operator backed by Secret Manager, or the Secret Manager CSI driver.

Required keys:

```
DATABASE_URL
RABBITMQ_URL
JWT_ACCESS_SECRET
JWT_REFRESH_SECRET
INTERNAL_TOKEN
SMTP_PASSWORD
WEBHOOK_SECRET_KEY        # 64 hex chars (32 bytes)
WEBHOOK_SECRET_KEYS       # optional rotation keys, id=hex64,...
GEMINI_API_KEY
STORAGE_ACCESS_KEY_ID
STORAGE_SECRET_ACCESS_KEY
```

Generate the signing secrets with at least 32 random bytes; outside development
the backends refuse short or placeholder values.

Workload Identity Federation for GKE is needed for the secret integration (ESO
or CSI), not for the application pods themselves: the pods make no Google Cloud
API calls. If you add a GCS adapter later, bind a Kubernetes ServiceAccount to a
Google ServiceAccount with access to the bucket.

## 6. Ingress, DNS and TLS

The overlay uses a GCE Ingress (`ingress.className: gce`) with:

- the gateway Service as `NodePort`,
- `kubernetes.io/ingress.global-static-ip-name: swiftdrop-ip`,
- `networking.gke.io/managed-certificates: swiftdrop-cert`.

Steps:

```sh
gcloud compute addresses create swiftdrop-ip --global
# Point swiftdrop.example.com at that address, then create the ManagedCertificate
# (or let the annotation above reference an existing one).
```

The GCE load balancer forwards to the gateway NodePort; the gateway still owns
the `/api/v1` contract and security headers. GKE's default health check uses
`/`; for a cheaper check, add a `BackendConfig` with `healthCheck.requestPath:
/healthz` and reference it from the gateway Service. That resource is
GKE-specific and intentionally not templated.

Gateway API on GKE is a viable alternative to GCE Ingress; this chart ships the
Ingress because it is simpler and stable across the local/GKE boundary.

## 7. Deploy

```sh
helm upgrade --install swiftdrop helm/swiftdrop \
  --namespace swiftdrop \
  --values helm/environments/values-gke.yaml \
  --set global.image.registry=us-central1-docker.pkg.dev/YOUR_PROJECT/swiftdrop \
  --set global.image.tag=1.0.0 \
  --set global.frontendBaseUrl=https://swiftdrop.example.com \
  --set ingress.host=swiftdrop.example.com \
  --set secrets.existingSecret=swiftdrop-secrets \
  --wait --timeout 15m
```

The migration hook must complete before Helm returns. Verify:

```sh
kubectl -n swiftdrop get pods,jobs,pvc
kubectl -n swiftdrop get ingress
kubectl -n swiftdrop logs job/swiftdrop-migrate
curl -fsS https://swiftdrop.example.com/healthz
```

Seeding demo data is a local/development action. Do not run `make k8s-seed`
against production.

## 8. Scaling, availability and observability

- `web` and `identity` are scaled by HPA (CPU 70%, min 2, max 6). `pricing`,
  `merchant`, `realtime` and the workers run 2 replicas. `parcel` is stateless
  only because object storage replaces the local PVC.
- A PodDisruptionBudget (`minAvailable: 1`) protects voluntary disruptions.
- Spread replicas across zones with `topologySpreadConstraints` if you add more
  than two nodes; not set by default to keep the local overlay identical.
- Logs go to stdout → Cloud Logging. `/metrics` is Prometheus-format; enable
  Managed Service for Prometheus and a PodMonitoring resource if required.
- Cloud Monitoring, uptime checks and alerts are deployment responsibilities,
  not part of this chart.

## 9. What must still be verified in the cloud

Before calling the GKE deployment production-ready, perform an authorized
deployment and verify:

1. Artifact Registry pull and image architecture.
2. Cloud SQL private connectivity, `sslmode=require`, migration Job success.
3. Broker connectivity and queue consumers after a broker failover.
4. Managed certificate issuance and HTTPS redirect (add a redirect if required).
5. GCLB health checks and NodePort routing.
6. NetworkPolicy enforcement with Dataplane V2, including kubelet probe traffic;
   adjust `networkPolicy.probeCIDRs` to the real node subnet.
7. HPA scaling under load and PDB drain behaviour.
8. Object storage upload/download and presigned URL behaviour.
9. Cloud Logging/Monitoring ingestion and alerting.
10. Backup/restore for the managed database and broker.

None of these are claimed as verified here. No billable resource was created.

## 10. Operational risks

- The chart's `global.smtp` values in `values-gke.yaml` are placeholders; SMTP
  credentials must come from the Secret.
- `values-gke.yaml` sets `storage.provider: neon`; an S3-compatible endpoint is
  fine, but confirm the bucket/credentials before deploying.
- RabbitMQ has no first-party GCP managed offering; the broker choice is an
  explicit architectural decision with backup implications.
- AI conversations, rate limits and guest sessions are process-local; run one
  replica or add shared state before scaling the AI service horizontally.
- The realtime hub is in-process; replicas each receive a subset of queued
  events. Multi-replica fan-out is future work.
