# Independent audit

## Evidence used

- Read-only repository review, Helm rendering (49 local / 56 GKE-dev resources),
  gateway parity, schema validation and kubeconform.
- Local k3d cluster restarted from a stopped state; 50/21/19 checks + Helm test.
- GCP inventory (project, billing, APIs, IAM, org policies) before provisioning.
- Runtime checks on GKE after deployment.

## Verdicts

| Area                        | Verdict                     | Note                                                                                            |
| --------------------------- | --------------------------- | ----------------------------------------------------------------------------------------------- |
| Helm chart structure/render | VERIFIED                    | lint/template/schema pass; library chart vendored for Argo CD                                   |
| Local runtime               | VERIFIED                    | cluster was stopped, restarted without deleting volumes; suites passed                          |
| GKE overlay                 | INCORRECT/MISSING initially | production-shaped `values-gke.yaml` was not deployable; added `values-gke-dev.yaml`             |
| GKE cloud prerequisites     | MISSING initially           | APIs, registry, auth plugin, identities and budget absent                                       |
| Documentation               | INCORRECT                   | `docs/kubernetes-status.md` and two historical reports still said Kubernetes was deferred       |
| Change hygiene              | RISK                        | Phase 1 work was uncommitted on `main`; moved to `feature/gke-production-delivery` with commits |
| Application source          | VERIFIED                    | no application logic changes needed                                                             |

## Defects found and fixed

1. **Doubled Artifact Registry image path.** `global.image.registry` ended in
   `/swiftdrop` while repositories already start with `swiftdrop/`. Fixed in both
   GKE overlays.
2. **Argo CD/GKE migration deadlock.** A PostSync migration Job cannot run while
   `parcel` readiness waits for the outbox schema. Migrations now run as a
   release pre-sync step; the GKE overlay disables the Helm hook.
3. **GKE NodeLocal/kube-dns egress.** Default-deny egress blocked DNS until the
   internal service/NodeLocal DNS paths were allowed.
4. **Ambient + kubelet probes.** Istio SNATs kubelet probes to
   `169.254.7.127`; until that source was allowed, every probe timed out. Added
   it to the GKE probe CIDRs.
5. **Ambient HBONE + NetworkPolicy.** HBONE port 15008 and intra-namespace
   traffic needed explicit ingress allowances; added namespace and mesh ingress
   policies.
6. **Single-node CPU scheduling.** Istiod's default 500m request (and app
   requests) exhausted 2 vCPU; Istiod/ztunnel/CNI/Argo CD/ESO requests were
   reduced, and GKE app requests right-sized.
7. **Stale status docs.** Rewritten; historical reports carry a superseded note.
8. **Migration Job evidence.** Removed the 24h TTL so the completed Job remains
   as evidence; GKE migrations use a pre-sync Job.

## Residual low-risk findings

- `istioctl analyze` reports overlapping sidecar-injector webhooks from the
  ambient install; no sidecar injection is used (namespace is ambient-only).
- Istio port names `postgres`, `amqp`, `smtp` are treated as TCP; correct for
  L4 ambient but flagged as informational by the analyzer.
- Public node has an external IP for image pulls; no application Service is
  public and the control plane is restricted to the operator IP.
