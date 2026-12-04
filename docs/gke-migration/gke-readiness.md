# GKE readiness assessment

GKE `1.35.8-gke.1796000`; Istio 1.31.3 supports Kubernetes 1.32–1.37.

| Component                                                                                               | Readiness            | Notes                                                                          |
| ------------------------------------------------------------------------------------------------------- | -------------------- | ------------------------------------------------------------------------------ |
| identity / pricing / parcel / merchant / realtime / notification-worker / webhook-worker / ai-assistant | READY                | amd64 images; non-root; HTTP probes; no hostPath/hostNetwork; Secret env refs  |
| web                                                                                                     | READY                | Next.js standalone on Node 24 Alpine; HTTP probe at `/`                        |
| gateway                                                                                                 | READY                | `nginxinc/nginx-unprivileged` on 8080; ClusterIP only; ingress disabled        |
| PostgreSQL/RabbitMQ                                                                                     | READY (dev)          | StatefulSets + `standard-rwo` PDs; zonal node; no HA/backup                    |
| Mailpit                                                                                                 | READY (dev)          | Deployment + emptyDir; email sink                                              |
| Proof storage                                                                                           | READY (dev)          | RWO PD, single parcel replica, `Recreate`                                      |
| Istio ambient                                                                                           | READY                | `global.platform=gke`, HBONE/SPIFFE verified; host-probe SNAT source allowed   |
| NetworkPolicy                                                                                           | READY                | GKE Dataplane V2 enforcement; default-deny with internal/mesh/probe allowances |
| Secret Manager/ESO                                                                                      | READY                | Workload Identity + secret-scoped IAM verified                                 |
| Argo CD                                                                                                 | READY                | Public repo, no credentials; automated sync/self-heal; Helm hooks mapped       |
| HPA/PDB                                                                                                 | NOT APPLICABLE (dev) | Disabled for single-node one-replica deployment; production overlay keeps them |
| Cloud SQL / managed broker / GCS / TLS / public LB                                                      | NOT USED             | Production evolution only                                                      |
| Multi-replica realtime/AI                                                                               | NOT READY            | Process-local state; scale after shared state/fan-out                          |
