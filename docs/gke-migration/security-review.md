# Security review

## Implemented controls

- Namespace enforces **restricted Pod Security**; every pod runs as a numeric
  non-root user, drops all capabilities, disables privilege escalation, uses
  `RuntimeDefault` seccomp, and mounts no service-account token.
- No hostPath, hostNetwork, privileged containers, Docker socket or fixed host
  ports.
- **Istio ambient mTLS** covers all `swiftdrop` workloads (HBONE + SPIFFE).
- **NetworkPolicy**: default-deny ingress/egress; internal ranges, DNS,
  kube-system, istio-system, HBONE and probe SNAT are explicitly allowed;
  internet HTTPS for identity, merchant, webhook-worker, AI and parcel (Neon
  Object Storage); SMTP submission (587) for identity, notification-worker and
  merchant; PostgreSQL (5432) for every database client and the migration Job.
- **Secrets**: Secret Manager + External Secrets + Workload Identity. No secret
  values in Git or Helm values. ESO GSA has secret-scoped accessor; node SA has
  only Artifact Registry reader + GKE default node roles.
- **Exposure**: gateway is ClusterIP; no application LoadBalancer/NodePort;
  access is private port-forward. Control plane is restricted to the operator
  IP. No domain/TLS/public ingress.
- **RBAC**: no application ServiceAccount permissions; token automount disabled.
- **Registry**: immutable tags in Artifact Registry; scanning enabled.
- Argo CD and Istio/ESO are private (Argo CD UI only via port-forward).

## Findings

| #   | Severity        | Finding                                                                                                                                  | Treatment                                                                                                                                                                                                       |
| --- | --------------- | ---------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 1   | High (resolved) | Alpine OpenSSL/zlib CVEs in custom images                                                                                                | Runtime `apk upgrade`; golang-migrate compiled from source with Go 1.27.4; final tag `gke-8b7b92a` has 0 Artifact Analysis findings in all 10 first-party images                                                |
| 2   | Medium          | Node has an ephemeral external IP                                                                                                        | Required for image pulls without Cloud NAT; no app exposure. Private nodes + NAT for production                                                                                                                 |
| 3   | Medium          | Control-plane endpoint is public, allow-listed to one dynamic IP                                                                         | Update authorized networks when the operator IP changes; use private endpoint/VPN in production                                                                                                                 |
| 4   | Low             | Egress allow-list is IP/port based, not FQDN                                                                                             | Only selected services can reach 443; Cloud NGFW FQDN policy is the production path                                                                                                                             |
| 5   | Low             | `istioctl analyze` reports overlapping sidecar-injector webhooks                                                                         | Ambient only; no sidecar injection. No runtime impact found                                                                                                                                                     |
| 6   | Medium          | Single node, no backups, no HA                                                                                                           | Explicit development scope; Cloud SQL/backups/regional cluster for production                                                                                                                                   |
| 7   | Medium          | Third-party images carry upstream CVEs (PostgreSQL 7 OS + gosu, Mailpit 26 OS + Go binary, nginx 68 OS) and are not in Artifact Analysis | Digest-pinned in the GKE overlay; Trivy scan recorded in `test-results.md`; all have upstream fixes. Controlled version bump + re-test before production; mirror into Artifact Registry for continuous scanning |
| 8   | Low             | Argo CD initial admin secret remains                                                                                                     | Retrieve and delete it; user should rotate/disable admin for shared use                                                                                                                                         |
| 9   | Low             | Budget alerts are notifications, not caps                                                                                                | Monitor the budget; teardown command is the hard stop                                                                                                                                                           |

## Image verification

All ten first-party images at `gke-8b7b92a` report **zero** findings in Artifact
Analysis (previously 8 HIGH in identity, 6 HIGH in web and 126 HIGH/CRITICAL in
migrations). Third-party images are pinned by digest, so a re-pushed tag cannot
silently change a running release. Their remaining upstream findings are recorded
in `test-results.md` and are treated as a version-bump item, not as a defect in
this deployment.

No unresolved Critical finding exists in first-party code or images.
