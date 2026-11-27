#!/bin/sh
# Representative end-to-end business workflow across roles and protocols:
#
#   customer creates a parcel
#   dispatcher assigns the seeded courier      (parcel.assigned.v1)
#   courier confirms pickup with photo proof   (PICKUP proof + PICKED_UP/IN_TRANSIT)
#   courier marks out for delivery             (status + history + outbox)
#   courier confirms delivery with photo proof (DELIVERY proof + DELIVERED)
#   customer/public reads the final state and the stored proof photo (PVC)
#
# Every assertion is a real HTTP response from the deployed cluster.
set -eu
. "$(dirname "$0")/lib.sh"

require_cmd curl python3
BASE_URL=${SMOKE_BASE_URL:-http://localhost:8080}
seed_env=${K8S_SEED_ENV:-${ROOT_DIR}/tmp/k8s-seed.env}
[ -f "$seed_env" ] || die "$seed_env not found. Run 'make k8s-seed' first."
load_env_file "$seed_env"

tmpdir=$(mktemp -d "${TMPDIR:-/tmp}/swiftdrop-workflow.XXXXXX")
trap 'rm -rf "$tmpdir"' EXIT INT TERM

failures=0
checks=0
pass() { checks=$((checks + 1)); printf 'PASS  %s\n' "$*"; }
fail() { checks=$((checks + 1)); failures=$((failures + 1)); printf 'FAIL  %s\n' "$*" >&2; }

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

json() {
    file=$1
    expr=$2
    python3 -c "import json,sys; d=json.load(open(sys.argv[1])); print($expr)" "$file" 2>/dev/null || true
}

# A valid 1x1 PNG accepted by the proof content validator.
python3 -c 'import base64,sys; open(sys.argv[1],"wb").write(base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="))' "$tmpdir/proof.png"

section() { printf '\n== %s ==\n' "$*"; }

section "accounts"
for role in CUSTOMER DISPATCHER COURIER_1; do
    case $role in
        CUSTOMER) email=$SEED_CUSTOMER_EMAIL; password=$SEED_CUSTOMER_PASSWORD ;;
        DISPATCHER) email=$SEED_DISPATCHER_EMAIL; password=$SEED_DISPATCHER_PASSWORD ;;
        COURIER_1) email=$SEED_COURIER_1_EMAIL; password=$SEED_COURIER_1_PASSWORD ;;
    esac
    jar="$tmpdir/$role.jar"
    status=$(login "$email" "$password" "$jar" "$tmpdir/$role.json") || status=000
    [ "$status" = "200" ] && pass "$role login" || fail "$role login returned $status"
done

section "customer creates a parcel"
zone_a=$(curl -sS "$BASE_URL/api/v1/zones" | python3 -c 'import json,sys; print(json.load(sys.stdin)["data"][0]["id"])')
zone_b=$(curl -sS "$BASE_URL/api/v1/zones" | python3 -c 'import json,sys; print(json.load(sys.stdin)["data"][1]["id"])')
quote=$(curl -sS -H 'Content-Type: application/json' \
    -d "{\"originZoneId\":\"$zone_a\",\"destinationZoneId\":\"$zone_b\",\"weightKg\":2,\"sizeCategory\":\"MEDIUM\"}" \
    "$BASE_URL/api/v1/pricing/estimate")
fee=$(printf '%s' "$quote" | python3 -c 'import json,sys; print(json.load(sys.stdin)["data"]["total"])')
status=$(curl -sS -o "$tmpdir/parcel.json" -w '%{http_code}' --max-time 15 -b "$tmpdir/CUSTOMER.jar" \
    -H 'Content-Type: application/json' \
    -d "{\"sender\":{\"name\":\"Workflow Sender\",\"phone\":\"+94770000011\",\"address\":\"10 Workflow Lane\",\"city\":\"Colombo\",\"zoneId\":\"$zone_a\"},\"recipient\":{\"name\":\"Workflow Recipient\",\"phone\":\"+94770000012\",\"address\":\"20 Delivery Road\",\"city\":\"Kandy\",\"zoneId\":\"$zone_b\"},\"weightKg\":2,\"sizeCategory\":\"MEDIUM\",\"description\":\"kubernetes workflow test\",\"expectedFee\":$fee}" \
    "$BASE_URL/api/v1/parcels") || status=000
parcel_id=$(json "$tmpdir/parcel.json" 'd["data"]["id"]')
tracking=$(json "$tmpdir/parcel.json" 'd["data"]["trackingNumber"]')
[ "$status" = "201" ] && [ -n "$parcel_id" ] && pass "parcel $tracking created" || fail "parcel creation returned $status"

section "dispatcher assigns courier"
courier_id=$(json "$tmpdir/COURIER_1.json" 'd["data"]["user"]["id"]')
status=$(curl -sS -o "$tmpdir/assign.json" -w '%{http_code}' --max-time 10 -b "$tmpdir/DISPATCHER.jar" \
    -H 'Content-Type: application/json' -X PUT \
    -d "{\"courierId\":\"$courier_id\",\"reason\":\"kubernetes workflow\"}" \
    "$BASE_URL/api/v1/dispatch/parcels/$parcel_id/assignment") || status=000
[ "$status" = "200" ] && pass "dispatcher assigned courier" || fail "assignment returned $status: $(head -c 200 "$tmpdir/assign.json")"

status=$(curl -sS -o "$tmpdir/workload.json" -w '%{http_code}' --max-time 10 -b "$tmpdir/DISPATCHER.jar" "$BASE_URL/api/v1/dispatch/workload") || status=000
[ "$status" = "200" ] && pass "dispatcher workload" || fail "dispatcher workload returned $status"

section "courier pickup with proof"
status=$(curl -sS -o "$tmpdir/pickup.json" -w '%{http_code}' --max-time 20 -b "$tmpdir/COURIER_1.jar" \
    -F "photo=@$tmpdir/proof.png;type=image/png" -F "note=workflow pickup" \
    "$BASE_URL/api/v1/courier/deliveries/$parcel_id/pickup") || status=000
pickup_status=$(json "$tmpdir/pickup.json" 'd["data"]["status"]')
if [ "$status" = "200" ] && [ "$pickup_status" = "IN_TRANSIT" ]; then
    pass "pickup proof committed, parcel IN_TRANSIT"
else
    fail "pickup returned $status ($pickup_status): $(head -c 300 "$tmpdir/pickup.json")"
fi

section "courier out for delivery"
status=$(curl -sS -o "$tmpdir/status.json" -w '%{http_code}' --max-time 10 -b "$tmpdir/COURIER_1.jar" \
    -H 'Content-Type: application/json' -d '{"status":"OUT_FOR_DELIVERY"}' \
    "$BASE_URL/api/v1/courier/deliveries/$parcel_id/status") || status=000
new_status=$(json "$tmpdir/status.json" 'd["data"]["status"]')
if [ "$status" = "200" ] && [ "$new_status" = "OUT_FOR_DELIVERY" ]; then
    pass "status update committed, parcel OUT_FOR_DELIVERY"
else
    fail "status update returned $status ($new_status): $(head -c 300 "$tmpdir/status.json")"
fi

section "courier delivery with proof"
status=$(curl -sS -o "$tmpdir/delivery.json" -w '%{http_code}' --max-time 20 -b "$tmpdir/COURIER_1.jar" \
    -F "photo=@$tmpdir/proof.png;type=image/png" -F "recipientName=Workflow Recipient" -F "note=workflow delivery" \
    "$BASE_URL/api/v1/courier/deliveries/$parcel_id/delivery") || status=000
delivery_status=$(json "$tmpdir/delivery.json" 'd["data"]["status"]')
proof_id=$(json "$tmpdir/delivery.json" 'd["data"]["proof"]["id"]')
if [ "$status" = "200" ] && [ "$delivery_status" = "DELIVERED" ]; then
    pass "delivery proof committed, parcel DELIVERED"
else
    fail "delivery returned $status ($delivery_status): $(head -c 300 "$tmpdir/delivery.json")"
fi

section "final state and proof storage"
status=$(curl -sS -o "$tmpdir/detail.json" -w '%{http_code}' --max-time 10 -b "$tmpdir/CUSTOMER.jar" "$BASE_URL/api/v1/parcels/$parcel_id") || status=000
final_status=$(json "$tmpdir/detail.json" 'd["data"]["status"]')
if [ "$status" = "200" ] && [ "$final_status" = "DELIVERED" ]; then
    pass "customer sees final DELIVERED state"
else
    fail "customer detail returned $status ($final_status)"
fi

status=$(curl -sS -o "$tmpdir/tracking.json" -w '%{http_code}' --max-time 10 "$BASE_URL/api/v1/tracking/$tracking") || status=000
tracking_status=$(json "$tmpdir/tracking.json" 'd["data"]["status"]')
if [ "$status" = "200" ] && [ "$tracking_status" = "DELIVERED" ]; then
    pass "public tracking shows DELIVERED"
else
    fail "public tracking returned $status ($tracking_status)"
fi

if [ -n "$proof_id" ]; then
    status=$(curl -sS -o "$tmpdir/photo.json" -w '%{http_code}' --max-time 10 -b "$tmpdir/CUSTOMER.jar" \
        "$BASE_URL/api/v1/parcels/$parcel_id/proofs/$proof_id/photo") || status=000
    photo_url=$(json "$tmpdir/photo.json" 'd["data"]["url"]')
    if [ "$status" = "200" ] && [ -n "$photo_url" ]; then
        pass "proof photo metadata available"
        case "$photo_url" in
            http*) content_status=$(curl -sS -o "$tmpdir/photo.bin" -w '%{http_code}' --max-time 10 "$photo_url" || true) ;;
            *) content_status=$(curl -sS -o "$tmpdir/photo.bin" -w '%{http_code}' --max-time 10 -b "$tmpdir/CUSTOMER.jar" "$BASE_URL$photo_url" || true) ;;
        esac
        if [ "$content_status" = "200" ] && python3 -c 'import sys
d = open(sys.argv[1], "rb").read(8)
sys.exit(0 if d.startswith(b"\x89PNG") or d.startswith(b"\xff\xd8") else 1)' "$tmpdir/photo.bin"; then
            pass "proof photo served from persistent storage"
        else
            fail "proof photo content returned $content_status ($(wc -c <"$tmpdir/photo.bin" | tr -d ' ') bytes)"
        fi
    else
        fail "proof photo metadata returned $status"
    fi
else
    fail "delivery response did not contain a proof id"
fi


section "merchant order and status synchronization"
if [ -n "${SEED_MERCHANT_API_KEY:-}" ] && [ -n "$zone_a" ]; then
    external_id="k8s-workflow-$(date +%s)"
    status=$(curl -sS -o "$tmpdir/merchant-order.json" -w '%{http_code}' --max-time 20 \
        -H "X-API-Key: $SEED_MERCHANT_API_KEY" -H 'Content-Type: application/json' \
        -d "{\"externalOrderId\":\"$external_id\",\"recipient\":{\"name\":\"Merchant Workflow Recipient\",\"phone\":\"+94770000031\",\"address\":\"30 Merchant Road\",\"city\":\"Colombo\",\"zoneId\":\"$zone_a\"},\"weightKg\":1.5,\"sizeCategory\":\"SMALL\",\"description\":\"kubernetes merchant workflow\"}" \
        "$BASE_URL/api/v1/merchant/orders") || status=000
    merchant_order=$(json "$tmpdir/merchant-order.json" 'd["data"]["orderId"]')
    merchant_tracking=$(json "$tmpdir/merchant-order.json" 'd["data"]["trackingNumber"]')
    [ "$status" = "201" ] && pass "merchant order created via API key ($merchant_tracking)" || fail "merchant order create returned $status"

    status=$(curl -sS -o "$tmpdir/unassigned.json" -w '%{http_code}' --max-time 10 -b "$tmpdir/DISPATCHER.jar" \
        "$BASE_URL/api/v1/dispatch/unassigned?pageSize=100") || status=000
    merchant_parcel=$(python3 -c '
import json, sys
data = json.load(open(sys.argv[1]))
for parcel in data.get("data", []):
    if parcel.get("trackingNumber") == sys.argv[2]:
        print(parcel.get("id", ""))
        break
' "$tmpdir/unassigned.json" "$merchant_tracking" 2>/dev/null || true)
    [ -n "$merchant_parcel" ] && pass "merchant parcel visible in the unassigned queue" || fail "merchant parcel not found in unassigned queue"

    if [ -n "$merchant_parcel" ]; then
        curl -sS -o /dev/null -X PUT -b "$tmpdir/DISPATCHER.jar" -H 'Content-Type: application/json' \
            -d "{\"courierId\":\"$courier_id\"}" "$BASE_URL/api/v1/dispatch/parcels/$merchant_parcel/assignment" || true
        status=$(curl -sS -o "$tmpdir/merchant-pickup.json" -w '%{http_code}' --max-time 20 -b "$tmpdir/COURIER_1.jar" \
            -F "photo=@$tmpdir/proof.png;type=image/png" "$BASE_URL/api/v1/courier/deliveries/$merchant_parcel/pickup") || status=000
        [ "$status" = "200" ] && pass "merchant parcel picked up" || fail "merchant parcel pickup returned $status"
        curl -sS -o /dev/null -b "$tmpdir/COURIER_1.jar" -H 'Content-Type: application/json' \
            -d '{"status":"OUT_FOR_DELIVERY"}' "$BASE_URL/api/v1/courier/deliveries/$merchant_parcel/status" || true
        status=$(curl -sS -o "$tmpdir/merchant-delivery.json" -w '%{http_code}' --max-time 20 -b "$tmpdir/COURIER_1.jar" \
            -F "photo=@$tmpdir/proof.png;type=image/png" -F "recipientName=Merchant Workflow Recipient" \
            "$BASE_URL/api/v1/courier/deliveries/$merchant_parcel/delivery") || status=000
        [ "$status" = "200" ] && pass "merchant parcel delivered" || fail "merchant parcel delivery returned $status"
    fi

    merchant_status=""
    i=0
    while [ "$i" -lt 30 ]; do
        curl -sS -o "$tmpdir/merchant-detail.json" -H "X-API-Key: $SEED_MERCHANT_API_KEY" \
            "$BASE_URL/api/v1/merchant/orders/$merchant_order" || true
        merchant_status=$(json "$tmpdir/merchant-detail.json" 'd["data"]["status"]')
        [ "$merchant_status" = "DELIVERED" ] && break
        sleep 2
        i=$((i + 2))
    done
    if [ "$merchant_status" = "DELIVERED" ]; then
        pass "merchant order snapshot synchronized to DELIVERED"
    else
        fail "merchant order snapshot status is '${merchant_status:-unknown}'"
    fi
    timeline_len=$(json "$tmpdir/merchant-detail.json" 'len(d["data"].get("timeline") or [])')
    if [ "${timeline_len:-0}" -ge 5 ]; then
        pass "merchant order timeline has $timeline_len status entries"
    else
        fail "merchant order timeline has ${timeline_len:-0} entries (expected 5)"
    fi
else
    fail "SEED_MERCHANT_API_KEY is missing from $seed_env"
fi

printf '\n%d checks, %d failure(s)\n' "$checks" "$failures"
[ "$failures" -eq 0 ]
