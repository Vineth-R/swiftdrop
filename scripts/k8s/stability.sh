#!/bin/sh
# Stability observation with representative traffic.
#
#   STABILITY_SECONDS=900 ./scripts/k8s/stability.sh
#
# Fails when any request is non-successful, a container restarts, a container is
# OOMKilled, the node reports pressure, or new warning events appear in the
# namespace during the observation window.
set -eu
. "$(dirname "$0")/lib.sh"

require_cmd kubectl curl python3
require_cluster

seconds=${STABILITY_SECONDS:-900}
interval=${STABILITY_INTERVAL:-5}
base=${SMOKE_BASE_URL:-http://localhost:8080}
tmpdir=$(mktemp -d "${TMPDIR:-/tmp}/swiftdrop-stability.XXXXXX")
trap 'rm -rf "$tmpdir"' EXIT INT TERM

# Created up front: an observation with no failure must still produce a report.
: >"$tmpdir/failures"
: >"$tmpdir/memory"
: >"$tmpdir/node-memory"

tracking=$(kubectl -n "$K8S_NAMESPACE" exec "${K8S_RELEASE}-postgres-0" -- \
    psql -U swiftdrop -d swiftdrop -tAc \
    'SELECT tracking_number FROM parcel.parcels ORDER BY created_at DESC LIMIT 1' 2>/dev/null | tr -d ' ')
[ -n "$tracking" ] || die "no seeded parcel found; run 'make k8s-seed' first"

start_iso=$(date -u +%Y-%m-%dT%H:%M:%SZ)
start_restarts=$(kubectl -n "$K8S_NAMESPACE" get pods -o jsonpath='{range .items[*]}{.status.containerStatuses[*].restartCount}{"\n"}{end}' | awk '{s += $1} END {print s + 0}')
start_mem=$(kubectl top node --no-headers | awk '{print $4}')

printf 'observing for %ss: %s %s\n' "$seconds" "$base" "tracking=$tracking"
end=$(( $(date +%s) + seconds ))
iterations=0
while [ "$(date +%s)" -lt "$end" ]; do
    iterations=$((iterations + 1))
    for path in /healthz / /api/v1/zones; do
        code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 "${base}${path}" || true)
        [ "$code" = "200" ] || printf 'GET %s -> %s\n' "$path" "$code" >>"$tmpdir/failures"
    done
    code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 "${base}/api/v1/tracking/${tracking}" || true)
    [ "$code" = "200" ] || printf 'GET tracking -> %s\n' "$code" >>"$tmpdir/failures"

    if [ $((iterations % 12)) -eq 0 ]; then
        code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 20 \
            -H 'Content-Type: application/json' \
            -d '{"message":"Where are the parcels in transit?"}' \
            "${base}/api/v1/ai/chat" || true)
        [ "$code" = "200" ] || printf 'POST ai/chat -> %s\n' "$code" >>"$tmpdir/failures"
        kubectl top pod -n "$K8S_NAMESPACE" --no-headers >>"$tmpdir/memory"
        kubectl top node --no-headers >>"$tmpdir/node-memory"
    fi
    sleep "$interval"
done

failures=0
failure_count=$(wc -l <"$tmpdir/failures" 2>/dev/null | tr -d ' ')
failure_count=${failure_count:-0}
[ "$failure_count" = "0" ] || failures=$((failures + 1))

end_restarts=$(kubectl -n "$K8S_NAMESPACE" get pods -o jsonpath='{range .items[*]}{.status.containerStatuses[*].restartCount}{"\n"}{end}' | awk '{s += $1} END {print s + 0}')
restart_delta=$((end_restarts - start_restarts))
[ "$restart_delta" -eq 0 ] || failures=$((failures + 1))

oom=$(kubectl -n "$K8S_NAMESPACE" get pods -o jsonpath='{range .items[*]}{.metadata.name}{" "}{.status.containerStatuses[*].lastState.terminated.reason}{" "}{.status.initContainerStatuses[*].lastState.terminated.reason}{"\n"}{end}' | grep -c OOMKilled || true)
[ "$oom" = "0" ] || failures=$((failures + 1))

pressure=$(kubectl describe node | grep -E 'MemoryPressure|DiskPressure|PIDPressure' | grep -c 'True' || true)
[ "$pressure" = "0" ] || failures=$((failures + 1))

new_warnings=$(kubectl -n "$K8S_NAMESPACE" get events -o json | python3 -c '
import json, sys
start = sys.argv[1]
data = json.load(sys.stdin)
count = 0
for event in data.get("items", []):
    if event.get("type") != "Warning":
        continue
    ts = event.get("lastTimestamp") or event.get("eventTime") or ""
    if ts >= start:
        count += 1
print(count)
' "$start_iso")

[ "$new_warnings" = "0" ] || failures=$((failures + 1))

end_mem=$(kubectl top node --no-headers | awk '{print $4}')

printf '\n== stability report ==\n'
printf 'iterations:        %s\n' "$iterations"
printf 'failed requests:   %s\n' "$failure_count"
printf 'restart delta:     %s\n' "$restart_delta"
printf 'OOMKilled:         %s\n' "$oom"
printf 'node pressure:     %s\n' "$pressure"
printf 'new warnings:      %s\n' "$new_warnings"
printf 'node memory:       %s -> %s\n' "$start_mem" "$end_mem"
if [ -s "$tmpdir/failures" ]; then
    printf 'failures:\n'
    sort "$tmpdir/failures" | uniq -c | head -20
fi
if [ -s "$tmpdir/memory" ]; then
    printf 'last memory sample:\n'
    tail -n 12 "$tmpdir/memory"
fi

[ "$failures" -eq 0 ]
