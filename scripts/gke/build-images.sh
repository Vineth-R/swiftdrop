#!/bin/sh
# Build linux/amd64 application images and push them to Artifact Registry.
set -eu
. "$(dirname "$0")/lib.sh"
require_gcloud
require_cmd docker go

tag=${IMAGE_TAG:-gke-$(git -C "$ROOT_DIR" rev-parse --short HEAD)}
log "building and publishing image tag ${tag}"
gcloud auth configure-docker "${REGION}-docker.pkg.dev" --quiet >/dev/null
rm -rf /tmp/gke-build
mkdir -p /tmp/gke-build
for service in identity parcel pricing merchant realtime ai-assistant notification-worker webhook-worker; do
    log "go build ${service}"
    mkdir -p "/tmp/gke-build/${service}"
    (cd "$ROOT_DIR" && CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -trimpath -ldflags='-s -w' \
        -o "/tmp/gke-build/${service}/service" "./apps/services/${service}")
    docker buildx build --platform linux/amd64 -f "$ROOT_DIR/infra/docker/go-cross.Dockerfile" \
        -t "${REGISTRY}/${service}:${tag}" --push "/tmp/gke-build/${service}" >/dev/null
done
log "build web (amd64)"
docker buildx build --platform linux/amd64 -f "$ROOT_DIR/infra/docker/web.Dockerfile" \
    -t "${REGISTRY}/web:${tag}" --push "$ROOT_DIR" >/dev/null
log "build migrations (amd64)"
docker buildx build --platform linux/amd64 -f "$ROOT_DIR/infra/docker/migrations.Dockerfile" \
    -t "${REGISTRY}/migrations:${tag}" --push "$ROOT_DIR" >/dev/null
log "image tag: ${tag}"
