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
  internet HTTPS only for identity, merchant, webhook-worker and AI.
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

| #   | Severity       | Finding                                                          | Treatment                                                                                       |
| --- | -------------- | ---------------------------------------------------------------- | ----------------------------------------------------------------------------------------------- |
| 1   | High (initial) | Alpine OpenSSL/zlib CVEs in custom images                        | Runtime `apk upgrade`; migration image rebuilt on Alpine 3.22; rebuild/rescan                   |
| 2   | Medium         | Node has an ephemeral external IP                                | Required for image pulls without Cloud NAT; no app exposure. Private nodes + NAT for production |
| 3   | Medium         | Control-plane endpoint is public, allow-listed to one dynamic IP | Update authorized networks when the operator IP changes; use private endpoint/VPN in production |
| 4   | Low            | Egress allow-list is IP/port based, not FQDN                     | Only selected services can reach 443; Cloud NGFW FQDN policy is the production path             |
| 5   | Low            | `istioctl analyze` reports overlapping sidecar-injector webhooks | Ambient only; no sidecar injection. No runtime impact found                                     |
| 6   | Medium         | Single node, no backups, no HA                                   | Explicit development scope; Cloud SQL/backups/regional cluster for production                   |
| 7   | Low            | Third-party images are not in Artifact Analysis                  | Official pinned images; CI Trivy remains the gate; mirror and scan for production               |
| 8   | Low            | Argo CD initial admin secret remains                             | Retrieve and delete it; user should rotate/disable admin for shared use                         |
| 9   | Low            | Budget alerts are notifications, not caps                        | Monitor the budget; teardown command is the hard stop                                           |

No unresolved Critical finding. The only High issues are the base-image CVEs,
which have a published fix and a rebuild in progress.
