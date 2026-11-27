#!/bin/sh
# Seed the Kubernetes database with the demo users, merchant and parcels.
#
# Runs the real seed commands from the host against a temporary port-forward, so
# the same code paths as `make seed` / `make seed-merchant` / `make seed-parcels`
# are exercised. Passwords are generated once and kept in tmp/k8s-seed.env
# (gitignored); they are never printed.
set -eu
. "$(dirname "$0")/lib.sh"

require_cmd kubectl go openssl
require_cluster

seed_env=${K8S_SEED_ENV:-${ROOT_DIR}/tmp/k8s-seed.env}
mkdir -p "$(dirname "$seed_env")"

# Base configuration (emails, merchant business fields, tracking prefix).
load_env_file "${ENV_FILE:-${ROOT_DIR}/.env}"
: "${POSTGRES_USER:=swiftdrop}"
: "${POSTGRES_DB:=swiftdrop}"
: "${POSTGRES_PASSWORD:?POSTGRES_PASSWORD is required}"

generate_password() {
    printf 'Sd%s9Z' "$(openssl rand -hex 12)"
}

if [ ! -f "$seed_env" ]; then
    umask 077
    {
        printf '# GENERATED local-only demo credentials for the Kubernetes cluster.\n'
        printf 'SEED_ADMIN_EMAIL=%s\n' "${SEED_ADMIN_EMAIL:-seed.admin@example.com}"
        printf 'SEED_ADMIN_PASSWORD=%s\n' "$(generate_password)"
        printf 'SEED_DISPATCHER_EMAIL=%s\n' "${SEED_DISPATCHER_EMAIL:-seed.dispatcher@example.com}"
        printf 'SEED_DISPATCHER_PASSWORD=%s\n' "$(generate_password)"
        printf 'SEED_COURIER_1_EMAIL=%s\n' "${SEED_COURIER_1_EMAIL:-seed.courier.1@example.com}"
        printf 'SEED_COURIER_1_PASSWORD=%s\n' "$(generate_password)"
        printf 'SEED_COURIER_2_EMAIL=%s\n' "${SEED_COURIER_2_EMAIL:-seed.courier.2@example.com}"
        printf 'SEED_COURIER_2_PASSWORD=%s\n' "$(generate_password)"
        printf 'SEED_CUSTOMER_EMAIL=%s\n' "${SEED_CUSTOMER_EMAIL:-seed.customer@example.com}"
        printf 'SEED_CUSTOMER_PASSWORD=%s\n' "$(generate_password)"
        printf 'SEED_MERCHANT_EMAIL=%s\n' "${SEED_MERCHANT_EMAIL:-seed.merchant@example.com}"
        printf 'SEED_MERCHANT_PASSWORD=%s\n' "$(generate_password)"
        printf 'SEED_MERCHANT_API_KEY=sdk_live_%s_%s\n' "$(openssl rand -hex 8)" "$(openssl rand -hex 24)"
    } >"$seed_env"
    chmod 600 "$seed_env"
fi

# Load the generated credentials and reuse the remaining seed fields from .env.
load_env_file "$seed_env"

# Heal a seed file written by an older generator: the merchant API key must
# match the documented sdk_live_<16 hex>_<48 hex> format.
case "${SEED_MERCHANT_API_KEY:-}" in
    sdk_live_*) ;;
    *)
        new_key="sdk_live_$(openssl rand -hex 8)_$(openssl rand -hex 24)"
        awk -v key="$new_key" '
            BEGIN { FS = OFS = "=" }
            /^SEED_MERCHANT_API_KEY=/ { print "SEED_MERCHANT_API_KEY=" key; next }
            { print }
        ' "$seed_env" >"${seed_env}.tmp"
        mv "${seed_env}.tmp" "$seed_env"
        chmod 600 "$seed_env"
        export SEED_MERCHANT_API_KEY="$new_key"
        ;;
esac

export APP_ENV=development
export ALLOW_REMOTE_SEED=1
export DATABASE_URL="postgres://${POSTGRES_USER}:${POSTGRES_PASSWORD}@localhost:15432/${POSTGRES_DB}?sslmode=disable"
unset DATABASE_URL_DIRECT || true

log "opening temporary port-forwards to ${K8S_RELEASE}-postgres and ${K8S_RELEASE}-identity"
kubectl -n "$K8S_NAMESPACE" port-forward "svc/${K8S_RELEASE}-postgres" 15432:5432 >/dev/null 2>&1 &
db_forward_pid=$!
kubectl -n "$K8S_NAMESPACE" port-forward "svc/${K8S_RELEASE}-identity" 18081:8081 >/dev/null 2>&1 &
identity_forward_pid=$!
trap 'kill "$db_forward_pid" "$identity_forward_pid" >/dev/null 2>&1 || true' EXIT INT TERM

# The merchant seed creates its owner through the Identity internal API, which
# is deliberately not routed by the public gateway.
export IDENTITY_BASE_URL=http://127.0.0.1:18081

i=0
until python3 -c 'import socket,sys
def up(port):
    s = socket.socket(); s.settimeout(1)
    return s.connect_ex(("127.0.0.1", port)) == 0
sys.exit(0 if up(15432) and up(18081) else 1)' 2>/dev/null; do
    i=$((i + 1))
    if [ "$i" -ge 60 ]; then
        die "seed port-forwards did not become available"
    fi
    sleep 1
done

cd "$ROOT_DIR"
log "seeding demo identity users"
go run ./apps/services/identity/seed

log "seeding approved demo merchant"
go run ./apps/services/merchant/seed

log "seeding demo parcels"
go run ./apps/services/parcel/seed

log "seeding complete"
log "credentials: $seed_env (gitignored, mode 600)"
log "demo emails: ${SEED_ADMIN_EMAIL}, ${SEED_DISPATCHER_EMAIL}, ${SEED_COURIER_1_EMAIL}, ${SEED_COURIER_2_EMAIL}, ${SEED_CUSTOMER_EMAIL}, ${SEED_MERCHANT_EMAIL}"
