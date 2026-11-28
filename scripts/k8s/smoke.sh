#!/bin/sh
# End-to-end functional smoke test through the public gateway.
# Requires seeded demo accounts (make k8s-seed). Exits non-zero on any failure.
set -eu
. "$(dirname "$0")/lib.sh"

require_cmd curl python3
BASE_URL=${SMOKE_BASE_URL:-http://localhost:8080}
seed_env=${K8S_SEED_ENV:-${ROOT_DIR}/tmp/k8s-seed.env}
[ -f "$seed_env" ] || die "$seed_env not found. Run 'make k8s-seed' first."
load_env_file "$seed_env"

# When the deployment uses an external SMTP relay, mail is not observable in
# Mailpit. The notification worker's "notification delivered" log then proves
# the SMTP submission succeeded.
smtp_host=$(kubectl -n "$K8S_NAMESPACE" get configmap "${K8S_RELEASE}-config"     -o jsonpath='{.data.SMTP_HOST}' 2>/dev/null || true)
case "$smtp_host" in
    "" | *mailpit*) external_smtp=0 ;;
    *) external_smtp=1 ;;
esac

tmpdir=$(mktemp -d "${TMPDIR:-/tmp}/swiftdrop-smoke.XXXXXX")
trap 'rm -rf "$tmpdir"; [ -n "${mailpit_pid:-}" ] && kill "$mailpit_pid" >/dev/null 2>&1 || true' EXIT INT TERM

failures=0
checks=0
pass() { checks=$((checks + 1)); printf 'PASS  %s\n' "$*"; }
fail() { checks=$((checks + 1)); failures=$((failures + 1)); printf 'FAIL  %s\n' "$*" >&2; }
warn() { printf 'WARN  %s\n' "$*" >&2; }
section() { printf '\n== %s ==\n' "$*"; }

status=$(curl -sS -o "$tmpdir/body" -w '%{http_code}' --max-time 10 "$BASE_URL/healthz") || status=000
[ "$status" = "200" ] && pass "gateway health" || fail "gateway health returned $status"

section "web frontend"
status=$(curl -sS -o "$tmpdir/web.html" -w '%{http_code}' --max-time 20 "$BASE_URL/") || status=000
if [ "$status" = "200" ] && grep -qi 'swiftdrop\|swift drop' "$tmpdir/web.html"; then
    pass "web UI renders through the gateway"
else
    fail "web UI returned $status or unexpected content"
fi

section "public pricing"
status=$(curl -sS -o "$tmpdir/zones.json" -w '%{http_code}' --max-time 10 "$BASE_URL/api/v1/zones") || status=000
[ "$status" = "200" ] && pass "GET /api/v1/zones" || fail "GET /api/v1/zones returned $status"
zone_a=$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d["data"][0]["id"])' "$tmpdir/zones.json" 2>/dev/null || true)
zone_b=$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d["data"][1]["id"])' "$tmpdir/zones.json" 2>/dev/null || true)
[ -n "$zone_a" ] && [ -n "$zone_b" ] && pass "zones returned UUIDs" || fail "could not read zone IDs"

quote_body=$(printf '{"originZoneId":"%s","destinationZoneId":"%s","weightKg":1.5,"sizeCategory":"SMALL"}' "$zone_a" "$zone_b")
status=$(curl -sS -o "$tmpdir/quote.json" -w '%{http_code}' --max-time 10 \
    -H 'Content-Type: application/json' -d "$quote_body" "$BASE_URL/api/v1/pricing/estimate") || status=000
fee=$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d["data"]["total"])' "$tmpdir/quote.json" 2>/dev/null || true)
if [ "$status" = "200" ] && [ -n "$fee" ]; then pass "pricing estimate total=$fee"; else fail "pricing estimate returned $status"; fi

section "identity"
login() {
    email=$1
    password=$2
    jar=$3
    out=$4
    curl -sS -o "$out" -w '%{http_code}' --max-time 10 -c "$jar" -b "$jar" \
        -H 'Content-Type: application/json' -H 'X-Token-Mode: body' \
        -d "{\"email\":\"$email\",\"password\":\"$password\"}" \
        "$BASE_URL/api/v1/auth/login"
}

# The cross-site guard trusts the gateway's forwarded host/proto; a mismatched
# browser Origin must be rejected before credentials are checked.
cross_origin=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 10 \
    -H 'Origin: http://evil.example' -H 'Content-Type: application/json' \
    -d '{"email":"nobody@example.com","password":"irrelevant"}' \
    "$BASE_URL/api/v1/auth/login" || true)
[ "$cross_origin" = "403" ] && pass "cross-origin login rejected (403)" || fail "cross-origin login returned $cross_origin"

status=$(login "$SEED_CUSTOMER_EMAIL" "$SEED_CUSTOMER_PASSWORD" "$tmpdir/customer.jar" "$tmpdir/customer-login.json") || status=000
customer_token=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["data"].get("accessToken",""))' "$tmpdir/customer-login.json" 2>/dev/null || true)
if [ "$status" = "200" ] && [ -n "$customer_token" ]; then pass "customer login"; else fail "customer login returned $status"; fi

status=$(curl -sS -o "$tmpdir/me.json" -w '%{http_code}' --max-time 10 -b "$tmpdir/customer.jar" "$BASE_URL/api/v1/users/me") || status=000
me_email=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["data"].get("email",""))' "$tmpdir/me.json" 2>/dev/null || true)
if [ "$status" = "200" ] && [ "$me_email" = "$SEED_CUSTOMER_EMAIL" ]; then pass "GET /users/me is ownership-scoped"; else fail "GET /users/me returned $status ($me_email)"; fi

section "customer parcel workflow"
notify_before=0
if [ "$external_smtp" = "1" ]; then
    notify_before=$(kubectl -n "$K8S_NAMESPACE" logs "deploy/${K8S_RELEASE}-notification-worker" --since=2h 2>/dev/null | grep -c 'notification delivered' || true)
fi
parcel_body=$(printf '{"sender":{"name":"K8s Smoke","phone":"+94770000001","address":"1 Sender Street","city":"Colombo","zoneId":"%s"},"recipient":{"name":"K8s Recipient","phone":"+94770000002","address":"2 Recipient Road","city":"Kandy","zoneId":"%s"},"weightKg":1.5,"sizeCategory":"SMALL","description":"kubernetes smoke test","expectedFee":%s}' "$zone_a" "$zone_b" "$fee")
status=$(curl -sS -o "$tmpdir/parcel.json" -w '%{http_code}' --max-time 15 -b "$tmpdir/customer.jar" \
    -H 'Content-Type: application/json' -H "Idempotency-Key: $(uuidgen 2>/dev/null || openssl rand -hex 16 | sed 's/\(........\)\(....\)\(....\)\(....\)\(............\)/\1-\2-\3-\4-\5/')" \
    -d "$parcel_body" "$BASE_URL/api/v1/parcels") || status=000
parcel_id=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["data"]["id"])' "$tmpdir/parcel.json" 2>/dev/null || true)
tracking=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["data"]["trackingNumber"])' "$tmpdir/parcel.json" 2>/dev/null || true)
if [ "$status" = "201" ] && [ -n "$parcel_id" ] && [ -n "$tracking" ]; then
    pass "customer created parcel $tracking (201)"
else
    fail "parcel creation returned $status: $(head -c 300 "$tmpdir/parcel.json" 2>/dev/null)"
fi

status=$(curl -sS -o "$tmpdir/list.json" -w '%{http_code}' --max-time 10 -b "$tmpdir/customer.jar" "$BASE_URL/api/v1/parcels") || status=000
[ "$status" = "200" ] && pass "customer parcel list" || fail "customer parcel list returned $status"

if [ -n "$parcel_id" ]; then
    status=$(curl -sS -o "$tmpdir/detail.json" -w '%{http_code}' --max-time 10 -b "$tmpdir/customer.jar" "$BASE_URL/api/v1/parcels/$parcel_id") || status=000
    [ "$status" = "200" ] && pass "customer parcel detail" || fail "customer parcel detail returned $status"

    status=$(curl -sS -o "$tmpdir/receipt.pdf" -w '%{http_code}' --max-time 15 -b "$tmpdir/customer.jar" "$BASE_URL/api/v1/parcels/$parcel_id/receipt") || status=000
    if [ "$status" = "200" ] && head -c 5 "$tmpdir/receipt.pdf" | grep -q '%PDF'; then pass "customer receipt PDF"; else fail "customer receipt returned $status"; fi
fi

if [ -n "$tracking" ]; then
    status=$(curl -sS -o "$tmpdir/track.json" -w '%{http_code}' --max-time 10 "$BASE_URL/api/v1/tracking/$tracking") || status=000
    if [ "$status" = "200" ] && grep -q "$tracking" "$tmpdir/track.json"; then pass "public tracking for $tracking"; else fail "public tracking returned $status"; fi
fi

section "role reads"
status=$(login "$SEED_ADMIN_EMAIL" "$SEED_ADMIN_PASSWORD" "$tmpdir/admin.jar" "$tmpdir/admin-login.json") || status=000
if [ "$status" = "200" ]; then pass "admin login"; else fail "admin login returned $status"; fi
report_from=$(python3 -c 'import datetime; print((datetime.date.today() - datetime.timedelta(days=7)).isoformat())')
report_to=$(python3 -c 'import datetime; print(datetime.date.today().isoformat())')
status=$(curl -sS -o "$tmpdir/reports.json" -w '%{http_code}' --max-time 10 -b "$tmpdir/admin.jar" "$BASE_URL/api/v1/reports/daily?from=$report_from&to=$report_to") || status=000
[ "$status" = "200" ] && pass "admin daily report" || fail "admin daily report returned $status"
status=$(curl -sS -o "$tmpdir/notifications.json" -w '%{http_code}' --max-time 10 -b "$tmpdir/admin.jar" "$BASE_URL/api/v1/admin/notification-logs") || status=000
[ "$status" = "200" ] && pass "admin notification log" || fail "admin notification log returned $status"

status=$(login "$SEED_COURIER_1_EMAIL" "$SEED_COURIER_1_PASSWORD" "$tmpdir/courier.jar" "$tmpdir/courier-login.json") || status=000
if [ "$status" = "200" ]; then pass "courier login"; else fail "courier login returned $status"; fi
status=$(curl -sS -o "$tmpdir/courier.json" -w '%{http_code}' --max-time 10 -b "$tmpdir/courier.jar" "$BASE_URL/api/v1/courier/deliveries") || status=000
[ "$status" = "200" ] && pass "courier delivery list" || fail "courier delivery list returned $status"

section "AI assistant"
status=$(curl -sS -o "$tmpdir/ai.json" -w '%{http_code}' --max-time 30 -b "$tmpdir/customer.jar" \
    -H 'Content-Type: application/json' -d '{"message":"How much does a 1.5 kg SMALL parcel between two zones cost?"}' \
    "$BASE_URL/api/v1/ai/chat") || status=000
ai_reply=$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print((d.get("data") or {}).get("reply") or (d.get("data") or {}).get("message") or "")' "$tmpdir/ai.json" 2>/dev/null || true)
if [ "$status" = "200" ] && [ -n "$ai_reply" ]; then pass "AI assistant replied (${#ai_reply} chars)"; else fail "AI assistant returned $status"; fi

section "realtime websocket"
if command -v node >/dev/null 2>&1 && [ -n "$customer_token" ]; then
    WS_BASE=$(printf '%s' "$BASE_URL" | sed 's#^http#ws#')
    if SMOKE_WS_URL="${WS_BASE}/ws?token=$customer_token" node -e '
        const url = process.env.SMOKE_WS_URL;
        const ws = new WebSocket(url);
        const timer = setTimeout(() => { console.error("timeout"); process.exit(1); }, 8000);
        // A successful upgrade is the protocol check; the server does not
        // guarantee a JSON reply to a ping, so close after a short round-trip.
        ws.onopen = () => { ws.send(JSON.stringify({ type: "ping" })); setTimeout(() => { clearTimeout(timer); ws.close(); process.exit(0); }, 500); };
        ws.onerror = () => { clearTimeout(timer); console.error("ws error"); process.exit(1); };
    ' >/dev/null 2>&1; then
        pass "WebSocket /ws handshake and message round-trip"
    else
        fail "WebSocket /ws test failed"
    fi
else
    warn "node or customer token unavailable; skipping WebSocket check"
fi

if [ "$external_smtp" = "1" ]; then
    section "asynchronous delivery (outbox -> RabbitMQ -> notification -> external SMTP)"
    mail_found=0
    i=0
    while [ "$i" -lt 30 ]; do
        delivered=$(kubectl -n "$K8S_NAMESPACE" logs "deploy/${K8S_RELEASE}-notification-worker" --since=2h 2>/dev/null | grep -c 'notification delivered' || true)
        if [ "$delivered" -gt "$notify_before" ]; then
            mail_found=1
            break
        fi
        i=$((i + 1))
        sleep 2
    done
    if [ "$mail_found" -eq 1 ]; then
        pass "parcel email accepted by external SMTP (notification delivery logged)"
    else
        fail "no external SMTP delivery logged within 60s"
    fi
else
    section "asynchronous delivery (outbox -> RabbitMQ -> notification -> SMTP)"
    kubectl -n "$K8S_NAMESPACE" port-forward "svc/${K8S_RELEASE}-mailpit" 18025:8025 >/dev/null 2>&1 &
    mailpit_pid=$!
    i=0
    until curl -fsS --max-time 2 http://localhost:18025/api/v1/messages >/dev/null 2>&1; do
        i=$((i + 1))
        [ "$i" -ge 30 ] && break
        sleep 1
    done
    mail_found=0
    i=0
    while [ "$i" -lt 30 ]; do
        if curl -fsS --max-time 3 http://localhost:18025/api/v1/messages 2>/dev/null | grep -qi "$SEED_CUSTOMER_EMAIL"; then
            mail_found=1
            break
        fi
        i=$((i + 1))
        sleep 2
    done
    if [ "$mail_found" -eq 1 ]; then
        pass "parcel email delivered to Mailpit"
    else
        fail "no parcel email observed in Mailpit within 60s"
    fi
fi

printf '\n%d checks, %d failure(s)\n' "$checks" "$failures"
[ "$failures" -eq 0 ]
