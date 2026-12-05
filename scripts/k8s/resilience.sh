#!/bin/sh
# Controlled resilience and lifecycle checks against the local cluster.
# Non-destructive: it deletes pods and restarts dependencies, never volumes.
set -eu
. "$(dirname "$0")/lib.sh"

require_cmd kubectl curl helm
require_cluster

failures=0
checks=0
pass() { checks=$((checks + 1)); printf 'PASS  %s\n' "$*"; }
fail() { checks=$((checks + 1)); failures=$((failures + 1)); printf 'FAIL  %s\n' "$*" >&2; }
section() { printf '\n== %s ==\n' "$*"; }

wait_deploy() {
    kubectl -n "$K8S_NAMESPACE" rollout status "deployment/$1" --timeout=180s >/dev/null 2>&1
}

psql_count() {
    kubectl -n "$K8S_NAMESPACE" exec "${K8S_RELEASE}-postgres-0" -- \
        psql -U swiftdrop -d swiftdrop -tAc 'SELECT count(*) FROM parcel.parcels' 2>/dev/null | tr -d ' '
}

gateway_code() {
    curl -s -o /dev/null -w '%{http_code}' --max-time 5 "http://localhost:8080$1" || true
}

section "baseline"
before_parcels=$(psql_count)
[ -n "$before_parcels" ] && pass "database reachable (${before_parcels} parcels)" || fail "database query failed"
[ "$(gateway_code /healthz)" = "200" ] && pass "gateway healthy before tests" || fail "gateway unhealthy before tests"

section "stateless pod recreation"
kubectl -n "$K8S_NAMESPACE" delete pod -l app.kubernetes.io/component=web --wait=false >/dev/null
wait_deploy "${K8S_RELEASE}-web" && pass "web pod recreated and ready" || fail "web did not recover"
web_code=""
i=0
while [ "$i" -lt 30 ]; do
    web_code=$(gateway_code /)
    [ "$web_code" = "200" ] && break
    sleep 1
    i=$((i + 1))
done
[ "$web_code" = "200" ] && pass "web traffic served after pod recreation" || fail "web returned $web_code after recreation"

kubectl -n "$K8S_NAMESPACE" delete pod -l app.kubernetes.io/component=parcel --wait=false >/dev/null
wait_deploy "${K8S_RELEASE}-parcel" && pass "parcel pod recreated and ready" || fail "parcel did not recover"

section "graceful shutdown (SIGTERM)"
pod=$(kubectl -n "$K8S_NAMESPACE" get pod -l app.kubernetes.io/component=webhook-worker -o jsonpath='{.items[0].metadata.name}')
kubectl -n "$K8S_NAMESPACE" exec "$pod" -- /bin/kill -TERM 1 >/dev/null 2>&1 || true
i=0
exit_code=""
while [ "$i" -lt 30 ]; do
    exit_code=$(kubectl -n "$K8S_NAMESPACE" get pod "$pod" -o jsonpath='{.status.containerStatuses[0].lastState.terminated.exitCode}' 2>/dev/null || true)
    [ -n "$exit_code" ] && break
    sleep 1
    i=$((i + 1))
done
if [ "$exit_code" = "0" ]; then
    pass "webhook-worker exited cleanly on SIGTERM (exit 0)"
else
    fail "SIGTERM exit code was '${exit_code:-unknown}' (expected 0)"
fi
kubectl -n "$K8S_NAMESPACE" delete pod "$pod" --wait=false >/dev/null 2>&1 || true
wait_deploy "${K8S_RELEASE}-webhook-worker" >/dev/null 2>&1 || true

section "message broker restart"
kubectl -n "$K8S_NAMESPACE" delete pod "${K8S_RELEASE}-rabbitmq-0" --wait=false >/dev/null
kubectl -n "$K8S_NAMESPACE" rollout status "statefulset/${K8S_RELEASE}-rabbitmq" --timeout=240s >/dev/null 2>&1 &&
    pass "rabbitmq pod restarted and became ready" || fail "rabbitmq did not recover"
rabbit_ready=1
for component in notification-worker realtime merchant webhook-worker; do
    wait_deploy "${K8S_RELEASE}-${component}" || rabbit_ready=0
done
[ "$rabbit_ready" = "1" ] && pass "all broker consumers reconnected" || fail "a broker consumer did not become ready"

# Consumers reconnect asynchronously after a broker restart; allow a bounded
# convergence window instead of sampling once.
missing=""
i=0
while [ "$i" -lt 45 ]; do
    consumers=$(kubectl -n "$K8S_NAMESPACE" exec "${K8S_RELEASE}-rabbitmq-0" -- rabbitmqctl -q list_queues name consumers 2>/dev/null || true)
    missing=""
    for queue in notification.parcel.created.v1 notification.parcel.status_changed.v1 webhook.parcel.status_changed.v1 realtime.parcel.status_changed.v1 realtime.parcel.assigned.v1 merchant.sync.queue; do
        line=$(printf '%s\n' "$consumers" | awk -v q="$queue" '$1 == q { print $2 }')
        if [ -z "$line" ] || [ "$line" -lt 1 ]; then missing="$missing $queue"; fi
    done
    [ -z "$missing" ] && break
    sleep 2
    i=$((i + 2))
done
if [ -z "$missing" ]; then
    pass "every durable queue has an active consumer"
else
    fail "queues without consumers after 90s:${missing}"
fi

section "database restart and data survival"
kubectl -n "$K8S_NAMESPACE" delete pod "${K8S_RELEASE}-postgres-0" --wait=false >/dev/null
kubectl -n "$K8S_NAMESPACE" rollout status "statefulset/${K8S_RELEASE}-postgres" --timeout=240s >/dev/null 2>&1 &&
    pass "postgres pod restarted and became ready" || fail "postgres did not recover"
db_recovered=1
for component in identity parcel pricing merchant realtime notification-worker; do
    wait_deploy "${K8S_RELEASE}-${component}" || db_recovered=0
done
[ "$db_recovered" = "1" ] && pass "database-backed services reconnected" || fail "a database-backed service did not recover"
after_parcels=$(psql_count)
if [ -n "$after_parcels" ] && [ "$after_parcels" -ge "$before_parcels" ]; then
    pass "parcel data survived the restart (${before_parcels} -> ${after_parcels})"
else
    fail "parcel count changed or unreadable (${before_parcels} -> ${after_parcels})"
fi

section "horizontal scaling of a stateless workload"
kubectl -n "$K8S_NAMESPACE" scale "deployment/${K8S_RELEASE}-web" --replicas=2 >/dev/null
kubectl -n "$K8S_NAMESPACE" rollout status "deployment/${K8S_RELEASE}-web" --timeout=120s >/dev/null 2>&1 &&
    pass "web scaled to 2 replicas" || fail "web did not scale to 2 replicas"
[ "$(gateway_code /)" = "200" ] && pass "traffic served across 2 replicas" || fail "gateway failed while scaled"
kubectl -n "$K8S_NAMESPACE" scale "deployment/${K8S_RELEASE}-web" --replicas=1 >/dev/null
kubectl -n "$K8S_NAMESPACE" rollout status "deployment/${K8S_RELEASE}-web" --timeout=120s >/dev/null 2>&1 || true

section "rolling configuration update"
kubectl -n "$K8S_NAMESPACE" rollout status "deployment/${K8S_RELEASE}-pricing" >/dev/null 2>&1 || true
: >"${TMPDIR:-/tmp}/swiftdrop-rollout-failures"
: >"${TMPDIR:-/tmp}/swiftdrop-rollout-loop"
(
    while [ -f "${TMPDIR:-/tmp}/swiftdrop-rollout-loop" ]; do
        code=$(gateway_code /api/v1/zones)
        [ "$code" = "200" ] || printf '%s\n' "$code" >>"${TMPDIR:-/tmp}/swiftdrop-rollout-failures"
        sleep 0.3
    done
) &
loop_pid=$!
helm upgrade "$K8S_RELEASE" "$K8S_HELM_CHART" -n "$K8S_NAMESPACE" \
    -f "$K8S_VALUES_LOCAL" -f "$K8S_VALUES_SECRETS" \
    --set "global.image.tag=${K8S_IMAGE_TAG}" \
    --set "global.image.registry=${K8S_REGISTRY_CLUSTER}" \
    --set global.logLevel=debug \
    --wait --timeout 5m >/dev/null 2>&1 || true
rm -f "${TMPDIR:-/tmp}/swiftdrop-rollout-loop"
wait "$loop_pid" 2>/dev/null || true
requests=$(wc -l <"${TMPDIR:-/tmp}/swiftdrop-rollout-failures" | tr -d ' ')
requests=${requests:-0}
if [ "$requests" = "0" ]; then
    pass "no failed gateway requests during the rolling update"
else
    fail "$requests non-200 gateway responses during the rolling update"
fi
for component in identity parcel pricing merchant realtime notification-worker ai-assistant webhook-worker web gateway; do
    wait_deploy "${K8S_RELEASE}-${component}" || fail "$component not ready after rolling update"
done
pass "all workloads ready after the rolling update"

section "restore managed configuration"
"${ROOT_DIR}/scripts/k8s/deploy.sh" >/dev/null 2>&1 &&
    pass "release restored to the committed configuration" || fail "restore deploy failed"

printf '\n%d checks, %d failure(s)\n' "$checks" "$failures"
[ "$failures" -eq 0 ]
