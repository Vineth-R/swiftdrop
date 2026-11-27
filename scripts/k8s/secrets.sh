#!/bin/sh
# Generate the gitignored Helm values file that carries local runtime secrets
# from .env. Never commit its output, never print secret values.
set -eu
. "$(dirname "$0")/lib.sh"

env_file=${ENV_FILE:-${ROOT_DIR}/.env}
[ -f "$env_file" ] || die "$env_file not found. Copy .env.example to .env and configure it."

# Read only the variables we need; never execute the file.
load_env_file "$env_file"

require_value() {
    name=$1
    eval "value=\${$name:-}"
    [ -n "$value" ] || die "$name is missing or empty in $env_file"
}

require_value POSTGRES_PASSWORD
require_value RABBITMQ_DEFAULT_PASS
require_value JWT_ACCESS_SECRET
require_value JWT_REFRESH_SECRET
require_value INTERNAL_TOKEN

[ "${#INTERNAL_TOKEN}" -ge 16 ] || die "INTERNAL_TOKEN must be at least 16 characters in development"
[ "${#JWT_ACCESS_SECRET}" -ge 16 ] || die "JWT_ACCESS_SECRET must be at least 16 characters in development"

for name in POSTGRES_PASSWORD RABBITMQ_DEFAULT_PASS; do
    eval "value=\${$name}"
    case "$value" in
        *[@:/?#%\[\]]*) die "$name contains a character that cannot be embedded in a URL" ;;
    esac
done

webhook_key=${WEBHOOK_SECRET_KEY:-}
if [ -n "$webhook_key" ]; then
    printf '%s' "$webhook_key" | grep -Eq '^[0-9a-fA-F]{64}$' ||
        die "WEBHOOK_SECRET_KEY must be exactly 64 hexadecimal characters when set"
fi

mkdir -p "$(dirname "$K8S_VALUES_SECRETS")"
umask 077
{
    printf '# GENERATED from %s by scripts/k8s/secrets.sh. Do not commit.\n' "$env_file"
    printf 'secrets:\n'
    printf '  create: true\n'
    printf '  postgresPassword: %s\n' "$(yaml_quote "$POSTGRES_PASSWORD")"
    printf '  rabbitmqPassword: %s\n' "$(yaml_quote "$RABBITMQ_DEFAULT_PASS")"
    printf '  jwtAccessSecret: %s\n' "$(yaml_quote "$JWT_ACCESS_SECRET")"
    printf '  jwtRefreshSecret: %s\n' "$(yaml_quote "$JWT_REFRESH_SECRET")"
    printf '  internalToken: %s\n' "$(yaml_quote "$INTERNAL_TOKEN")"
    printf '  webhookSecretKey: %s\n' "$(yaml_quote "${WEBHOOK_SECRET_KEY:-}")"
    printf '  webhookSecretKeys: %s\n' "$(yaml_quote "${WEBHOOK_SECRET_KEYS:-}")"
    # The local Mailpit sink accepts unauthenticated SMTP. .env may hold
    # personal SMTP credentials for the Compose stack; never copy them into the
    # cluster. Production SMTP secrets come from the external Secret instead.
    printf '  smtpPassword: ""\n'
    # Local-only stack deliberately does not need cloud/provider credentials:
    # AI runs with the mock provider, proof storage is the local PVC and Google
    # login is not exercised. Never copy those .env secrets into the cluster.
    printf '  geminiApiKey: ""\n'
    printf '  storageAccessKeyId: ""\n'
    printf '  storageSecretAccessKey: ""\n'
    printf '  googleClientId: ""\n'
    printf '  googleClientSecret: ""\n' 
} >"$K8S_VALUES_SECRETS"
chmod 600 "$K8S_VALUES_SECRETS"

log "wrote $K8S_VALUES_SECRETS (mode 600, gitignored)"
