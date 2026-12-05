# Cost estimation and FinOps

Pricing date: 2026-11-28. Region us-central1, USD, on-demand list prices. No
committed-use or sustained-use discounts. Taxes excluded.

## Monthly estimate

| Item                                                                            | Units | Rate             | Monthly         |
| ------------------------------------------------------------------------------- | ----- | ---------------- | --------------- |
| GKE control plane                                                               | 730 h | $0.10/h          | $73.00          |
| GKE free-tier credit (one zonal Standard/Autopilot cluster per billing account) | 730 h | up to $74.40     | **-$73.00**     |
| e2-standard-2 node                                                              | 730 h | $0.067/h         | $48.92          |
| 50 GB pd-balanced boot disk                                                     | 50 GB | ~$0.10/GB-month  | $5.00           |
| 4 GB PVCs (1+1+2 GiB)                                                           | 4 GB  | ~$0.10/GB-month  | $0.40           |
| Node ephemeral external IP                                                      | 730 h | ~$0.005/h        | $3.65           |
| Artifact Registry (~1 GB)                                                       | 1 GB  | $0.10/GB-month   | $0.10           |
| Secret Manager (1 active version)                                               | 1     | free tier likely | $0.00           |
| Egress/logging (small dev traffic)                                              | —     | —                | ~$1.00          |
| **Expected total**                                                              |       |                  | **~$58/month**  |
| Worst case if the free-tier credit is unavailable                               |       |                  | **~$131/month** |

Other horizons: ~$1.90 per 24 hours; ~$13.50 per 7 days; ~$58 per 30 days.

No Cloud SQL, Cloud NAT, load balancer, static IP, Cloud DNS, managed
certificate, GPU or managed broker is provisioned. Those are production
additions and would materially change the estimate.

## Controls

- $100/month billing budget with alerts at every $10 (10–100%).
- All resources named `swiftdrop-*`; cluster/node labels
  `swiftdrop-managed=true,environment=dev`.
- One node, one replica per workload, no HPA/PDB locally.
- `make gke-audit` inventories resources; `make gke-cleanup` destroys them.
- Cleanup retains the budget, and by default the Secret Manager secret and
  Artifact Registry images (`DELETE_SECRET=1` / `DELETE_IMAGES=1` opt in).
- Budget alerts are **not** a hard spending cap.
- Billing data is delayed; no BigQuery billing export was configured, so actual
  invoiced amounts were not available at report time.
