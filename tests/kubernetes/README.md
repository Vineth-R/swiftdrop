# Kubernetes verification tests

The Kubernetes acceptance tests are executable shell suites in `scripts/k8s/`
because they need a live k3d cluster, Docker, Helm and kubectl. They are
deliberately not Go tests (they do not need PostgreSQL or the Go toolchain) and
not Playwright tests (they exercise the HTTP/WebSocket/async behaviour directly).

| Suite                                                                 | Command                                   | Checks |
| --------------------------------------------------------------------- | ----------------------------------------- | ------ |
| Cluster, workload, network and security                               | `make k8s-verify`                         | 50     |
| API + asynchronous email                                              | `make k8s-smoke`                          | 21     |
| Customer → dispatch → pickup → delivery with proofs and merchant sync | `make k8s-smoke-workflow`                 | 19     |
| Pod/dependency recovery, SIGTERM, scaling, rolling update             | `./scripts/k8s/resilience.sh`             | 17     |
| Helm test                                                             | `helm test swiftdrop -n swiftdrop --logs` | 1      |

Static checks that do not need a cluster:

```sh
make k8s-validate   # gateway parity, helm lint, helm template, kubeconform
make k8s-dry-run    # server-side dry-run (needs the cluster)
```

Evidence for the recorded run is in
[`docs/kubernetes-verification.md`](../../docs/kubernetes-verification.md).
