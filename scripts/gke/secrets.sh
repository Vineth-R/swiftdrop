#!/bin/sh
# Publish the GKE runtime environment to Secret Manager and bind External
# Secrets to read it. Values are read from .env and never printed.
set -eu
. "$(dirname "$0")/lib.sh"
require_gcloud
require_cmd python3

[ -f "${ROOT_DIR}/.env" ] || die "${ROOT_DIR}/.env is required"
python3 - <<'PY'
import json,os
env={}
for line in open('.env'):
    line=line.strip()
    if not line or line.startswith('#') or '=' not in line: continue
    k,v=line.split('=',1)
    if len(v)>=2 and v[0]==v[-1] and v[0] in "\"'": v=v[1:-1]
    env[k]=v
required=['POSTGRES_PASSWORD','RABBITMQ_DEFAULT_PASS','JWT_ACCESS_SECRET','JWT_REFRESH_SECRET','INTERNAL_TOKEN','WEBHOOK_SECRET_KEY']
missing=[k for k in required if not env.get(k)]
if missing: raise SystemExit('missing .env values: '+','.join(missing))
user=env.get('POSTGRES_USER','swiftdrop'); db=env.get('POSTGRES_DB','swiftdrop'); ruser=env.get('RABBITMQ_DEFAULT_USER','swiftdrop')
incluster_url=f"postgres://{user}:{env['POSTGRES_PASSWORD']}@swiftdrop-postgres:5432/{db}?sslmode=disable"
database_url=env.get('GKE_DATABASE_URL') or incluster_url
database_url_direct=env.get('GKE_DATABASE_URL_DIRECT') or database_url
data={
 'POSTGRES_PASSWORD':env['POSTGRES_PASSWORD'],
 'RABBITMQ_PASSWORD':env['RABBITMQ_DEFAULT_PASS'],
 'DATABASE_URL':database_url,
 'DATABASE_URL_DIRECT':database_url_direct,
 'RABBITMQ_URL':f"amqp://{ruser}:{env['RABBITMQ_DEFAULT_PASS']}@swiftdrop-rabbitmq:5672/",
 'JWT_ACCESS_SECRET':env['JWT_ACCESS_SECRET'],
 'JWT_REFRESH_SECRET':env['JWT_REFRESH_SECRET'],
 'INTERNAL_TOKEN':env['INTERNAL_TOKEN'],
 'WEBHOOK_SECRET_KEY':env['WEBHOOK_SECRET_KEY'],
 'WEBHOOK_SECRET_KEYS':env.get('WEBHOOK_SECRET_KEYS',''),
 'SMTP_HOST':env.get('SMTP_HOST',''),
 'SMTP_PORT':env.get('SMTP_PORT','587'),
 'SMTP_USER':env.get('SMTP_USER',''),
 'SMTP_PASSWORD':env.get('SMTP_PASSWORD',''),
 'SMTP_FROM':env.get('SMTP_FROM',''),
 'SMTP_FROM_NAME':env.get('SMTP_FROM_NAME','SwiftDrop Support'),
 'SMTP_REPLY_TO':env.get('SMTP_REPLY_TO',''),
 'SMTP_SECURE':env.get('SMTP_SECURE','auto'),
 'SUPPORT_EMAIL':env.get('SUPPORT_EMAIL',''),
 'GEMINI_API_KEY':env.get('GEMINI_API_KEY',''),
 'STORAGE_ACCESS_KEY_ID':env.get('GKE_STORAGE_ACCESS_KEY_ID') or env.get('STORAGE_ACCESS_KEY_ID',''),
 'STORAGE_SECRET_ACCESS_KEY':env.get('GKE_STORAGE_SECRET_ACCESS_KEY') or env.get('STORAGE_SECRET_ACCESS_KEY',''),
 'GOOGLE_CLIENT_ID':env.get('GOOGLE_CLIENT_ID',''),
 'GOOGLE_CLIENT_SECRET':env.get('GOOGLE_CLIENT_SECRET',''),
}
open('/tmp/swiftdrop-gke-env.json','w').write(json.dumps(data))
os.chmod('/tmp/swiftdrop-gke-env.json',0o600)
if len(data['INTERNAL_TOKEN'])<32 or len(data['JWT_ACCESS_SECRET'])<32:
    raise SystemExit('JWT_ACCESS_SECRET and INTERNAL_TOKEN must be at least 32 characters')
if len(data['WEBHOOK_SECRET_KEY'])!=64:
    raise SystemExit('WEBHOOK_SECRET_KEY must be 64 hex characters')
PY
trap 'rm -f /tmp/swiftdrop-gke-env.json' EXIT INT TERM
if gcloud secrets describe swiftdrop-gke-env --project="$PROJECT_ID" >/dev/null 2>&1; then
    gcloud secrets versions add swiftdrop-gke-env --data-file=/tmp/swiftdrop-gke-env.json --project="$PROJECT_ID" >/dev/null
else
    gcloud secrets create swiftdrop-gke-env --replication-policy=automatic \
        --labels=swiftdrop-managed=true,environment=dev --project="$PROJECT_ID" >/dev/null
    gcloud secrets versions add swiftdrop-gke-env --data-file=/tmp/swiftdrop-gke-env.json --project="$PROJECT_ID" >/dev/null
fi
gcloud secrets add-iam-policy-binding swiftdrop-gke-env \
    --member="serviceAccount:swiftdrop-eso@${PROJECT_ID}.iam.gserviceaccount.com" \
    --role="roles/secretmanager.secretAccessor" --project="$PROJECT_ID" >/dev/null
gcloud iam service-accounts add-iam-policy-binding "swiftdrop-eso@${PROJECT_ID}.iam.gserviceaccount.com" \
    --member="serviceAccount:${PROJECT_ID}.svc.id.goog[external-secrets/external-secrets]" \
    --role="roles/iam.workloadIdentityUser" --project="$PROJECT_ID" >/dev/null
log "Secret Manager secret swiftdrop-gke-env updated; External Secrets bound"
