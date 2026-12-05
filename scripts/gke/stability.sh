#!/bin/sh
# 15-minute GKE stability observation with representative traffic.
set -eu
. "$(dirname "$0")/lib.sh"
require_gke_context
port=${GKE_TEST_PORT:-18080}
started=0
if ! curl -fsS --max-time 2 "http://localhost:${port}/healthz" >/dev/null 2>&1; then
    kubectl -n "$K8S_NAMESPACE" port-forward svc/swiftdrop-gateway "${port}:8080" >/tmp/gke-stability-pf.log 2>&1 &
    pf=$!
    started=1
    trap 'kill "$pf" >/dev/null 2>&1 || true' EXIT INT TERM
    i=0
    until curl -fsS --max-time 2 "http://localhost:${port}/healthz" >/dev/null 2>&1; do
        i=$((i + 1)); [ "$i" -ge 30 ] && die "gateway port-forward did not become ready"; sleep 1
    done
fi
export K8S_CONTEXT="$EXPECTED_CONTEXT" K8S_NAMESPACE K8S_RELEASE SMOKE_BASE_URL="http://localhost:${port}"
STABILITY_SECONDS=${STABILITY_SECONDS:-900} "${ROOT_DIR}/scripts/k8s/stability.sh"
