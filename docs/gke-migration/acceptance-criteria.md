# Acceptance-criteria ledger

Statuses: PASSED / IN PROGRESS / BLOCKED / NOT APPLICABLE. Every PASSED item has
runtime or command evidence in `test-results.md` or the verification docs.

| Gate | Item                                                    | Status                                          |
| ---- | ------------------------------------------------------- | ----------------------------------------------- |
| A    | Existing app architecture understood                    | PASSED                                          |
| A    | Previous implementation independently reviewed          | PASSED                                          |
| A    | Compose functionality compared                          | PASSED                                          |
| A    | Kubernetes/Helm audited                                 | PASSED                                          |
| A    | Critical/High issues remediated                         | PASSED                                          |
| A    | Previous claims re-verified                             | PASSED                                          |
| B    | k3d cluster accessible (after restart)                  | PASSED                                          |
| B    | Local workloads healthy                                 | PASSED                                          |
| B    | Local networking/routing/probes                         | PASSED                                          |
| B    | Local functional/resilience tests                       | PASSED                                          |
| B    | Local resource budget evaluated                         | PASSED (8 GiB host caveat)                      |
| C    | Per-service GKE compatibility assessed                  | PASSED                                          |
| C    | Autopilot vs Standard compared/selected                 | PASSED                                          |
| C    | Supported APIs/versions                                 | PASSED (1.35.8)                                 |
| C    | Environment-specific Helm validated                     | PASSED                                          |
| C    | Cloud networking/identity/storage designs               | PASSED                                          |
| C    | Cost estimate completed                                 | PASSED                                          |
| D    | Account/project/billing                                 | PASSED                                          |
| D    | Budget alerts ($10 steps)                               | PASSED                                          |
| D    | CLI/kubectl/Helm/GKE plugin                             | PASSED                                          |
| D    | Authentication/project/IAM/quota checks                 | PASSED                                          |
| D    | Region selected                                         | PASSED (us-central1-a)                          |
| D    | Explicit provisioning authorization                     | PASSED (recorded)                               |
| E    | APIs/network/registry/identities                        | PASSED                                          |
| E    | Images built/published (amd64)                          | PASSED                                          |
| E    | Cluster created/accessible/context verified             | PASSED                                          |
| F    | Secrets available; workload identities                  | PASSED                                          |
| F    | Helm lint/render/validation                             | PASSED                                          |
| F    | Argo CD install succeeds                                | PASSED                                          |
| F    | Jobs complete/workloads Ready                           | PASSED                                          |
| F    | PVCs bound; no image/scheduling crash loops             | PASSED                                          |
| G    | DNS/internal service communication                      | PASSED                                          |
| G    | External dependencies reachable (allow/deny)            | PASSED                                          |
| G    | NetworkPolicies enforced                                | PASSED (denied web egress; allowed merchant/AI) |
| G    | Private routing/port-forward                            | PASSED                                          |
| G    | No public internal services                             | PASSED                                          |
| H    | Smoke/integration/E2E workflows                         | PASSED                                          |
| H    | Auth/authz, workers, messaging, DB, persistence         | PASSED                                          |
| I    | Graceful shutdown/pod recreation/dependency recovery    | PASSED                                          |
| I    | Argo CD upgrade/rollback delivery                       | PASSED                                          |
| I    | Scaling validated                                       | PASSED                                          |
| I    | Resources measured                                      | PASSED                                          |
| J    | Least privilege/no public exposure/no committed secrets | PASSED                                          |
| J    | Security contexts verified                              | PASSED                                          |
| J    | Logging/monitoring/troubleshooting                      | PASSED                                          |
| K    | Inventory/cost/automation/cleanup/local compatibility   | PASSED                                          |
| K    | Final adversarial review                                | IN PROGRESS                                     |
| —    | 15-minute GKE stability observation                     | IN PROGRESS                                     |

Production-only items (Cloud SQL, managed broker, TLS/public ingress, HA,
backups, shared realtime/AI state) are explicitly out of scope and are not
claimed as verified.
