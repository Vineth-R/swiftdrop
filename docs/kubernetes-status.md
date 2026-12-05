# Kubernetes status

**Last updated:** 2026-11-28

Kubernetes is no longer deferred. The repository contains a verified local k3d
deployment and a deployed GKE development environment.

## Implemented

- Helm umbrella chart `helm/swiftdrop` and shared library chart
  `helm/swiftdrop-library`.
- Local overlay `helm/environments/values-local.yaml`, GKE overlays under
  `helm/environments/`, JSON Schema validation and fail-fast render guards.
- Deployments for identity, parcel, pricing, merchant, realtime,
  notification-worker, ai-assistant, webhook-worker, web and the nginx gateway;
  StatefulSets for PostgreSQL and RabbitMQ; Mailpit; a migration Job; PVCs,
  NetworkPolicies, Ingress and optional HPA/PDB.
- k3d configuration (`infra/k3d/cluster.yaml`), namespace with restricted Pod
  Security (`infra/kubernetes/namespace.yaml`), an immutable migration image and
  the `scripts/k8s/` + `make k8s-*` workflows.
- Automated local verification: 50 acceptance checks, 21 API/async checks, 19
  customer/dispatch/pickup/delivery/merchant checks, 17 resilience checks, Helm
  test and a 15-minute stability observation (recorded in
  [kubernetes-verification.md](kubernetes-verification.md)).

## GKE

The GKE development deployment is live in `us-central1-a` (project
`sharp-maker-516018-j7`): a single-zone GKE Standard node, in-cluster
PostgreSQL/RabbitMQ/Mailpit, Secret Manager + External Secrets, Istio ambient
mTLS, Argo CD and private port-forward access. See
[kubernetes-gke.md](kubernetes-gke.md) and `docs/gke-migration/`. Do not describe
it as fully production-ready: managed data services, TLS/public ingress, HA and
backups are future work, and the environment can be torn down on request.

## Historical reports

`docs/implementation/FINAL_ACCEPTANCE_REPORT.md` and
`docs/implementation/FINAL_IMPLEMENTATION_STATUS.md` predate this work and carry
a superseded-status note. Their statements that Kubernetes was out of scope are
historical, not current.

## Operations

- Local: [kubernetes.md](kubernetes.md)
- GKE: [kubernetes-gke.md](kubernetes-gke.md)
- Evidence: [kubernetes-verification.md](kubernetes-verification.md)
