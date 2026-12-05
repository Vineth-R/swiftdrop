#!/bin/sh
# The Compose gateway (infra/nginx/default.conf) and the Kubernetes gateway
# (helm/swiftdrop/files/nginx.conf) must expose the same location blocks. The
# transport details differ (listen port, variable upstreams, real_ip), but a
# route added to one without the other would silently diverge.
set -eu
. "$(dirname "$0")/lib.sh"

compose_conf="${ROOT_DIR}/infra/nginx/default.conf"
k8s_conf="${ROOT_DIR}/helm/swiftdrop/files/nginx.conf"

extract() {
    grep -E '^[[:space:]]*location[[:space:]]' "$1" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]\+/ /g' | sort
}

compose_routes=$(mktemp)
k8s_routes=$(mktemp)
trap 'rm -f "$compose_routes" "$k8s_routes"' EXIT
extract "$compose_conf" >"$compose_routes"
extract "$k8s_conf" >"$k8s_routes"

if ! diff -u "$compose_routes" "$k8s_routes" >/dev/null 2>&1; then
    echo "error: gateway location blocks differ between Compose and Kubernetes" >&2
    diff -u "$compose_routes" "$k8s_routes" >&2 || true
    exit 1
fi

echo "gateway parity OK ($(wc -l <"$compose_routes" | tr -d ' ') location blocks)"
