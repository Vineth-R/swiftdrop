# Authorization record

The operator authorized the following scope on 2026-11-28 (paraphrased from the
instruction message; no credentials are recorded here):

- Use the minimum memory practical; keep it a development deployment.
- Use the in-cluster/default component set for PostgreSQL, RabbitMQ and Mailpit
  rather than managed cloud services.
- Configure egress for the services that need it.
- No domain and no TLS; private access is acceptable.
- Set budget alerts in $10 increments.
- Use GKE **Standard**, not Autopilot; lowest-cost architecture; us-central1-a.
- No backups or managed data services; this is an educational service.
- Use Istio ambient mode for mTLS.
- Use Argo CD for delivery.
- Use Secret Manager for environment variables.
- Install and configure the GKE auth plugin.
- Keep the environment for about a month, with a teardown command and an audit
  for resources not torn down.
- Commit the work in multiple commits on a feature branch.

## Scope actually executed

- Project `sharp-maker-516018-j7`; zone `us-central1-a`; one zonal Standard
  cluster, one `e2-standard-2` node; in-cluster PostgreSQL/RabbitMQ/Mailpit;
  proof PVC; Istio ambient; ESO + Secret Manager; Argo CD; private port-forward;
  no public LB/domain/TLS; $100 budget with $10 alerts.
- Images are in **Artifact Registry** (the current Google registry). GCR (`gcr.io`)
  is the legacy service and was not used.
- The in-cluster database is used instead of the production Neon database to
  avoid running migrations/seeds against production data and cross-cloud
  latency. Neon remains the production external-database option.
- Google Cloud has no free default domain for GKE; the private access choice
  removes the need for one.

No billable resource outside this scope was created. The budget is the only
resource intentionally retained after cleanup.
