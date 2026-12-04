# Resource inventory

## Google Cloud resources created

| Resource                         | Name / value                                                            | Notes                                    |
| -------------------------------- | ----------------------------------------------------------------------- | ---------------------------------------- |
| Project                          | `sharp-maker-516018-j7`                                                 | pre-existing; billing enabled            |
| GKE cluster                      | `swiftdrop-gke`, `us-central1-a`, 1.35.8                                | zonal Standard, DPv2, Workload Identity  |
| Node pool                        | `default-pool`, 1 × e2-standard-2                                       | autoscaling off; auto-repair/upgrade on  |
| Boot disk                        | 50 GB pd-balanced                                                       | attached to the node                     |
| PVC disks                        | `pvc-*` 1 GiB                                                           | RabbitMQ only                            |
| VPC                              | `swiftdrop-vpc`                                                         | custom mode                              |
| Subnet                           | `swiftdrop-us-central1` 10.10.0.0/20                                    | pods 10.20.0.0/14; services 10.24.0.0/20 |
| Firewall                         | `gke-swiftdrop-gke-*-all`, `-vms`                                       | GKE-created; internal ranges only        |
| Artifact Registry                | `swiftdrop` (Docker, us-central1)                                       | 10 images, tag `gke-8b7b92a`             |
| Secret Manager                   | `swiftdrop-gke-env`                                                     | 3 versions; ESO reads latest             |
| Service accounts                 | `swiftdrop-gke-node`, `swiftdrop-eso`                                   | least privilege                          |
| IAM                              | AR reader + default node role; secret accessor + Workload Identity user | scoped                                   |
| Budget                           | `SwiftDrop GKE dev (100 USD, 10 USD steps)`                             | $100, 10 thresholds                      |
| Control-plane authorized network | `112.135.73.22/32`, `61.245.169.102/32`, `112.135.70.152/32`            | dynamic operator IPs                     |

## External managed (Neon)

| Resource       | Name                                    | Notes                             |
| -------------- | --------------------------------------- | --------------------------------- |
| Neon project   | `proud-rice-63339713` (`swiftdrop`)     | existing                          |
| Branch         | `gke-dev` (`br-falling-voice-ben0wsgo`) | branched from production          |
| Database       | `swiftdrop_gke`                         | isolated from `neondb`            |
| Object storage | `swiftdrop-gke-proofs`                  | private, branch-scoped            |
| Credential     | `swiftdrop-gke`                         | storage read/write, branch-scoped |

## Not created

- No public Service, LoadBalancer, forwarding rule, static IP, Cloud NAT,
  Cloud Router, Cloud SQL, managed broker, Cloud DNS, managed certificate,
  Prometheus/Grafana/Loki stack, or node pool beyond the default.

## Kubernetes inventory

`swiftdrop` namespace: 11 Deployments, 1 StatefulSet (RabbitMQ), 12 Services,
34 NetworkPolicies, 1 PVC, 1 ExternalSecret, plus the release migration Jobs.
Platform namespaces: `argocd`, `external-secrets`, `istio-system`,
`gmp-system`, `kube-system`.

## Retained by default on teardown

- Budget (no cost by itself).
- Secret Manager secret (unless `DELETE_SECRET=1`).
- Artifact Registry images (unless `DELETE_IMAGES=1`).
- Neon `gke-dev` branch, `swiftdrop_gke` database, `swiftdrop-gke-proofs`
  bucket and the branch-scoped credential. These are outside GCP and must be
  deleted in Neon separately.

Everything else in the table is deleted by `make gke-cleanup`.
