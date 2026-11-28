# GKE development deployment

**Status:** deployed and verified in `us-central1-a` (2026-11-28).
**Scope:** one-zone GKE Standard development cluster with in-cluster data
services, private access, Istio ambient mTLS, Secret Manager, and Argo CD.
**Not production-ready:** no Cloud SQL/managed broker/backups, public TLS/domain,
HA, shared realtime/AI state, or WAF.

Detailed evidence: [`docs/gke-migration/`](gke-migration/).

## 1. What is running

| Item                | Value                                                                   |
| ------------------- | ----------------------------------------------------------------------- |
| Project             | `sharp-maker-516018-j7` ("Swift Drop")                                  |
| Region / zone       | `us-central1` / `us-central1-a`                                         |
| Cluster             | `swiftdrop-gke`, GKE Standard zonal, `1.35.8-gke.1796000`               |
| Node                | 1 × `e2-standard-2` (2 vCPU/8 GiB), 50 GB pd-balanced                   |
| Namespace / release | `swiftdrop` / `swiftdrop`                                               |
| Registry            | `us-central1-docker.pkg.dev/sharp-maker-516018-j7/swiftdrop`            |
| Image tag           | `gke-8b7b92a` (patched Alpine, zero first-party CVE findings)           |
| Delivery            | Argo CD 3.6.3 application `swiftdrop`, automated sync/prune/self-heal   |
| Mesh                | Istio ambient 1.31.3, `global.platform=gke`, HBONE + SPIFFE mTLS        |
| Secrets             | Secret Manager `swiftdrop-gke-env` → ExternalSecret `swiftdrop-secrets` |
| Data                | In-cluster PostgreSQL 16, RabbitMQ 4.1, Mailpit; PVC proof storage      |
| Access              | Private `kubectl port-forward`; no public Service/LB/domain/TLS         |
| Budget              | $100/month, alerts every $10                                            |

All swiftdrop pods are Ready. The app includes identity, pricing, parcel,
merchant, realtime, notification-worker, ai-assistant, webhook-worker, web and
the nginx gateway, plus the in-cluster data services.

## 2. Why this architecture

- **Standard zonal, not Autopilot:** zonal RWO persistent disks for PostgreSQL,
  RabbitMQ and proofs; predictable cost; no admission mutation of low requests.
- **In-cluster data services:** the operator asked for the default components;
  RabbitMQ has no first-party managed GCP service, and Cloud SQL would add cost
  and a data migration for an educational deployment.
- **Private access:** no domain was available and GCP does not provide a free
  default domain for GKE. Port-forward avoids public cleartext auth and LB/TLS
  cost. Public HTTPS is a separate, authorized production step.
- **Artifact Registry:** Google's current Docker registry. GCR (`gcr.io`) is the
  legacy service and is not used.
- **Neon:** the production database remains Neon. This dev cluster deliberately
  uses an isolated in-cluster PostgreSQL so migrations/seeds cannot touch
  production data. Switching to Neon later is a values/secret change
  (`global.database.external=true`, real `DATABASE_URL`; ideally a Neon branch).

## 3. Prerequisites and commands

Prerequisites: `gcloud` authenticated, project Owner, billing enabled, Docker,
`kubectl`, Helm, `gke-gcloud-auth-plugin`, `istioctl` (installed by bootstrap).

```sh
make gke-preflight        # read-only project/API/budget/cluster check
make gke-plan             # architecture and cost envelope
make gke-provision        # VPC, identities, registry, cluster, Secret Manager
make gke-bootstrap        # namespace, Istio ambient, ESO, Argo CD, Application
make gke-deploy           # build/push, migrate, commit tag, wait for Argo CD
make gke-test             # private-access functional verification
make gke-status
make gke-logs
make gke-audit            # inventory / leftover audit
make gke-cost             # estimate + inventory
make gke-cleanup-plan
CONFIRM_DELETE=swiftdrop-gke make gke-cleanup
```

`gke-deploy` stores the runtime environment in Secret Manager from `.env` (DB and
Rabbit URLs are composed for the in-cluster Services), builds amd64 images,
runs migrations **before** the application rollout, commits the immutable tag,
and waits for Argo CD.

## 4. Access

```sh
export KUBECONFIG="$HOME/.kube/swiftdrop-gke"
kubectl -n swiftdrop port-forward svc/swiftdrop-gateway 18080:8080
# http://localhost:18080
kubectl -n swiftdrop port-forward svc/swiftdrop-mailpit 18025:8025
```

### Email

GKE sends mail through the external SMTP relay configured in `.env`. The
provider host and submission port are committed in the GKE overlay; the sender,
user, password, reply-to, security mode and support address are read from Secret
Manager through `global.smtp.fromSecret`, so a personal address never appears in
Git. `make gke-secrets` publishes the values and the identity, notification and
merchant pods read them from the Kubernetes Secret.

The egress NetworkPolicy allows only TCP/587 to the internet for those three
senders. Mailpit remains deployed as a local fallback for Compose and for
development, but it is not used while `global.smtp.host` points at the relay.
For an external relay the smoke suite verifies SMTP acceptance through the
notification worker log (`notification delivered`) instead of reading Mailpit,
because test recipients such as `example.com` are not real mailboxes.

To change the relay, update `.env`, run `make gke-secrets`, force the
ExternalSecret sync and restart the three sender deployments.

Argo CD UI:

```sh
kubectl -n argocd port-forward svc/argocd-server 8081:443
# https://localhost:8081  (self-signed; accept)
kubectl -n argocd get secret argocd-initial-admin-secret \
  -o jsonpath='{.data.password}' | base64 -d
```

Delete the initial admin secret after retrieving the password. No application
Service is public; the node's external IP is used only for image pulls.

### Google sign-in

Google sign-in is optional and is enabled only when `GOOGLE_CLIENT_ID`,
`GOOGLE_CLIENT_SECRET` and `GOOGLE_REDIRECT_URI` are all set. The client ID and
secret are runtime secrets and come from Secret Manager (`make gke-secrets`
uploads them from `.env`); the redirect URI is plain Helm configuration in
`helm/environments/values-gke-dev.yaml` and must exactly match an Authorized
redirect URI on the OAuth client. With the documented port-forward it is:

```
http://localhost:18080/api/v1/auth/google/callback
```

Create or edit the OAuth client in the Google Cloud Console
(APIs & Services → Credentials). `gcloud` cannot create a general OAuth web
client: the only related command group (`gcloud alpha iap oauth-clients`) is
deprecated and its API was shut down on 2026-03-19. After changing the client
secret in the console, update `.env`, run `make gke-secrets`, force the
ExternalSecret sync and restart the identity deployment.

## 5. Security and networking

- Restricted Pod Security, non-root, no privilege escalation, dropped
  capabilities, RuntimeDefault seccomp.
- Istio ambient mTLS (HBONE/SPIFFE) for all application workloads.
- Default-deny ingress/egress; internal/DNS/HBONE/istio-system/probe SNAT are
  allowed, and internet HTTPS only for identity, merchant, webhook-worker and AI.
- Control plane authorized to the operator IP only. Update it when the IP changes.
- Secret Manager + External Secrets + Workload Identity; no secrets in Git.
- No public application Service, ingress, load balancer, static IP or Cloud NAT.

## 6. Operational notes

- **Migrations:** `scripts/gke/migrate.sh`; Argo CD's Helm hook is disabled in the
  GKE overlay because a PostSync hook deadlocks on a fresh in-cluster schema.
- **Images:** `scripts/gke/build-images.sh` cross-compiles Go binaries for
  linux/amd64 and builds web/migrations with buildx. Do not use `latest`. The
  migration image compiles golang-migrate from source with the repository's Go
  toolchain. First-party images are tagged with the git short SHA; PostgreSQL,
  RabbitMQ, Mailpit and nginx are pinned by digest in the GKE overlay, so a
  re-pushed upstream tag cannot change a release.
- **Chart dependency:** `helm/swiftdrop/charts/swiftdrop-library-0.1.0.tgz` is
  vendored in Git because Argo CD does not build chart dependencies. Refresh it
  with `helm dependency build helm/swiftdrop` after changing the library chart.
- **Argo CD:** target branch is `feature/gke-production-delivery`; after merging
  to `development`/`main`, update `infra/gke/argocd/application.yaml`.
- **Rollback:** Git revert + Argo CD sync is the supported rollback. Helm
  rollback would not roll back database schema/data.
- **Resource limits:** requests are intentionally small for the single 2-vCPU
  node; limits remain at chart defaults. Istiod/ztunnel/CNI/Argo CD/ESO requests
  were reduced to fit.
- **Known low-risk analyzer warning:** overlapping sidecar-injector webhooks
  from the ambient install; no sidecar injection is used.

## 7. Cost

Expected ~$58/month in us-central1 (node ~$49, boot disk ~$5, PVCs ~$0.4,
external IP ~$3.65, AR/egress/logging ~$1). The $73 GKE control-plane fee is
covered by the $74.40 monthly credit for one zonal Standard cluster. Worst case
without the credit is ~$131/month. No Cloud SQL/NAT/LB/static IP. See
[gke-migration/cost-estimation.md](gke-migration/cost-estimation.md).

## 8. Teardown and audit

`make gke-cleanup-plan` prints boundaries. `CONFIRM_DELETE=swiftdrop-gke make gke-cleanup`
deletes the Argo CD Application, namespace/PVCs/PDs, cluster, leftover PVC
disks, node/ESO service accounts, VPC/subnet/firewalls. By default it keeps the
budget, Secret Manager secret and Artifact Registry images; pass
`DELETE_SECRET=1` / `DELETE_IMAGES=1` to remove those too.
`make gke-audit` lists what remains. Deleting the cluster alone does **not**
guarantee every disk/secret/image is gone.

## 9. Production evolution (not implemented)

- Regional GKE Standard + multiple nodes/topology spread + PDB.
- Cloud SQL PostgreSQL with automated backups/PITR; managed or HA RabbitMQ.
- Object storage for proofs (Neon/S3-compatible; no GCS adapter today).
- Secret Manager CSI/External Secrets with Workload Identity (already used).
- GKE Gateway/GCE Ingress + managed certificate + Cloud DNS + static IP.
- Private nodes + Cloud NAT, Cloud Armor/WAF, VPC-SC, audit logging.
- HPA on metrics, shared realtime fan-out and shared AI conversation state.
- Cloud Monitoring alerts, Managed Prometheus, log retention/cost review.
- Workload Identity for any future GCP API access; no long-lived keys.

Do not describe the development deployment as production-ready.
