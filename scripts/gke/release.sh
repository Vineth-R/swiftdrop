#!/bin/sh
# Build/publish images, run migrations against the in-cluster database, commit
# the immutable tag, and wait for Argo CD to converge.
set -eu
. "$(dirname "$0")/lib.sh"
require_gcloud
require_gke_context

tag=${IMAGE_TAG:-gke-$(git -C "$ROOT_DIR" rev-parse --short HEAD)}
log "release tag ${tag}"
IMAGE_TAG="$tag" "${ROOT_DIR}/scripts/gke/build-images.sh"

# On a newly provisioned cluster the PostgreSQL StatefulSet is created by Argo CD
# only after the Application exists. Ensure the Application is applied before
# waiting for the database; migrations then unblock the app readiness.
kubectl apply -f "${ROOT_DIR}/infra/gke/argocd/application.yaml" >/dev/null

python3 - "$ROOT_DIR/helm/environments/values-gke-dev.yaml" "$tag" <<'PY'
import re,sys
p,tag=sys.argv[1],sys.argv[2]
s=open(p).read()
s=re.sub(r'(?m)^(\s*tag:\s*)"[^"]*"$', r'\1"%s"' % tag, s, count=1)
open(p,'w').write(s)
PY

git -C "$ROOT_DIR" add helm/environments/values-gke-dev.yaml
git -C "$ROOT_DIR" commit -m "release(gke): deploy image ${tag}" >/dev/null
git -C "$ROOT_DIR" push origin "$(git -C "$ROOT_DIR" branch --show-current)" >/dev/null

kubectl -n argocd annotate application swiftdrop argocd.argoproj.io/refresh=hard --overwrite >/dev/null 2>&1 || true
# Wait for PostgreSQL before running migrations; this also covers the first sync.
kubectl -n "$K8S_NAMESPACE" rollout status statefulset/swiftdrop-postgres --timeout=600s
IMAGE_TAG="$tag" "${ROOT_DIR}/scripts/gke/migrate.sh"
i=0
while [ "$i" -lt 120 ]; do
    state=$(kubectl -n argocd get application swiftdrop -o jsonpath='{.status.sync.status}/{.status.health.status}/{.status.operationState.phase}' 2>/dev/null || true)
    log "Argo CD: ${state:-waiting}"
    case "$state" in
        Synced/Healthy/Succeeded) break ;;
    esac
    sleep 10
    i=$((i + 10))
done
[ "$state" = "Synced/Healthy/Succeeded" ] || die "Argo CD did not converge (last: ${state:-unknown})"
log "release ${tag} is Synced/Healthy"
