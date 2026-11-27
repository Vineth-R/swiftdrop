# Resource inventory

## Google Cloud resources created

| Resource                         | Name / value                                                            | Notes                                    |
| -------------------------------- | ----------------------------------------------------------------------- | ---------------------------------------- |
| Project                          | `sharp-maker-516018-j7`                                                 | pre-existing; billing enabled            |
| GKE cluster                      | `swiftdrop-gke`, `us-central1-a`, 1.35.8                                | zonal Standard, DPv2, Workload Identity  |
| Node pool                        | `default-pool`, 1 × e2-standard-2                                       | autoscaling off; auto-repair/upgrade on  |
| Boot disk                        | 50 GB pd-balanced                                                       | attached to the node                     |
| PVC disks                        | `pvc-*` 1+1+2 GiB                                                       | PostgreSQL, RabbitMQ, proofs             |
| VPC                              | `swiftdrop-vpc`                                                         | custom mode                              |
| Subnet                           | `swiftdrop-us-central1` 10.10.0.0/20                                    | pods 10.20.0.0/14; services 10.24.0.0/20 |
| Firewall                         | `gke-swiftdrop-gke-*-all`, `-vms`                                       | GKE-created; internal ranges only        |
| Artifact Registry                | `swiftdrop` (Docker, us-central1)                                       | 10 images, tag `gke-8b7b92a`             |
| Secret Manager                   | `swiftdrop-gke-env`                                                     | 1 active version; ESO reads it           |
| Service accounts                 | `swiftdrop-gke-node`, `swiftdrop-eso`                                   | least privilege                          |
| IAM                              | AR reader + default node role; secret accessor + Workload Identity user | scoped                                   |
| Budget                           | `SwiftDrop GKE dev (100 USD, 10 USD steps)`                             | $100, 10 thresholds                      |
| Control-plane authorized network | `112.135.73.22/32`                                                      | operator IP                              |

## Not created

- No public Service, LoadBalancer, forwarding rule, static IP, Cloud NAT,
  Cloud Router, Cloud SQL, managed broker, Cloud DNS, managed certificate,
  Prometheus/Grafana/Loki stack, or node pool beyond the default.

## Kubernetes inventory

`swiftdrop` namespace: 11 Deployments, 2 StatefulSets, 13 Services, 22
NetworkPolicies, 3 PVCs, 1 ExternalSecret, plus the release migration Jobs.
Platform namespaces: `argocd`, `external-secrets`, `istio-system`,
`gmp-system`, `kube-system`.

## Retained by default on teardown

- Budget (no cost by itself).
- Secret Manager secret (unless `DELETE_SECRET=1`).
- Artifact Registry images (unless `DELETE_IMAGES=1`).

Everything else in the table is deleted by `make gke-cleanup`.
