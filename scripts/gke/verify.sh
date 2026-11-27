#!/bin/sh
# Verify the GKE development deployment: Argo CD, Istio ambient mTLS, ESO,
# private exposure, egress, and the full application smoke/workflow suites.
set -eu
. "$(dirname "$0")/lib.sh"
require_gcloud
require_gke_context

failures=0
check() { if "$@"; then printf 'PASS  %s\n' "$*"; else printf 'FAIL  %s\n' "$*" >&2; failures=$((failures + 1)); fi; }

state=$(kubectl -n argocd get application swiftdrop -o jsonpath='{.status.sync.status}/{.status.health.status}' 2>/dev/null || true)
[ "$state" = "Synced/Healthy" ] && printf 'PASS  Argo CD application Synced/Healthy\n' || { printf 'FAIL  Argo CD state %s\n' "${state:-missing}" >&2; failures=$((failures + 1)); }
kubectl -n external-secrets get pods --no-headers | grep -q Running && printf 'PASS  External Secrets running\n' || { printf 'FAIL  External Secrets not running\n' >&2; failures=$((failures + 1)); }
kubectl -n swiftdrop get externalsecret swiftdrop-secrets -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' | grep -qx True && printf 'PASS  Secret Manager ExternalSecret synced\n' || { printf 'FAIL  ExternalSecret not synced\n' >&2; failures=$((failures + 1)); }
istioctl_bin=${ISTIOCTL:-/tmp/istio-1.31.3/bin/istioctl}
if [ -x "$istioctl_bin" ] && "$istioctl_bin" ztunnel-config workloads 2>/dev/null | grep -q '^swiftdrop.*HBONE'; then
    printf 'PASS  Istio ambient HBONE workloads present\n'
else
    printf 'FAIL  Istio ambient HBONE workloads not found\n' >&2; failures=$((failures + 1))
fi
public=$(kubectl -n swiftdrop get services --no-headers | awk '$2=="LoadBalancer" || $2=="NodePort" {print $1}')
[ -z "$public" ] && printf 'PASS  no public application Service\n' || { printf 'FAIL  public Services: %s\n' "$public" >&2; failures=$((failures + 1)); }
kubectl -n swiftdrop get pvc --no-headers | awk '$2!="Bound"{exit 1}' && printf 'PASS  all PVCs Bound\n' || { printf 'FAIL  unbound PVC\n' >&2; failures=$((failures + 1)); }

# Private gateway access for functional tests.
port=${GKE_TEST_PORT:-18080}
started=0
if ! curl -fsS --max-time 2 "http://localhost:${port}/healthz" >/dev/null 2>&1; then
    kubectl -n swiftdrop port-forward svc/swiftdrop-gateway "${port}:8080" >/tmp/gke-verify-pf.log 2>&1 &
    pf=$!
    started=1
    trap 'kill "$pf" >/dev/null 2>&1 || true' EXIT INT TERM
    i=0
    until curl -fsS --max-time 2 "http://localhost:${port}/healthz" >/dev/null 2>&1; do
        i=$((i + 1)); [ "$i" -ge 30 ] && die "gateway port-forward did not become ready"; sleep 1
    done
fi

export K8S_CONTEXT="$EXPECTED_CONTEXT" K8S_NAMESPACE K8S_RELEASE
export SMOKE_BASE_URL="http://localhost:${port}"
"${ROOT_DIR}/scripts/k8s/smoke.sh"
"${ROOT_DIR}/scripts/k8s/smoke-workflow.sh"

printf '\nGKE verification failures: %s\n' "$failures"
[ "$failures" -eq 0 ]
