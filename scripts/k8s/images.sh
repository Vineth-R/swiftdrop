#!/bin/sh
# Build and publish the application images to the local k3d registry.
#
#   scripts/k8s/images.sh build   # build + tag (no push)
#   scripts/k8s/images.sh push    # push the current tag
#   scripts/k8s/images.sh all     # build + push
set -eu
. "$(dirname "$0")/lib.sh"

action=${1:-all}
case "$action" in
    build | push | all) ;;
    *)
        echo "usage: $0 [build|push|all]" >&2
        exit 2
        ;;
esac

require_docker
require_cmd docker

services="identity parcel pricing merchant realtime ai-assistant notification-worker webhook-worker web migrations"
platform_arg=""
if [ -n "$K8S_IMAGE_PLATFORM" ]; then
    platform_arg="--platform ${K8S_IMAGE_PLATFORM}"
fi

if [ "$action" = "build" ] || [ "$action" = "all" ]; then
    for service in $services; do
        case "$service" in
            web)
                dockerfile="${ROOT_DIR}/infra/docker/web.Dockerfile"
                build_args=""
                ;;
            migrations)
                dockerfile="${ROOT_DIR}/infra/docker/migrations.Dockerfile"
                build_args=""
                ;;
            *)
                dockerfile="${ROOT_DIR}/infra/docker/go.Dockerfile"
                build_args="--build-arg SERVICE=${service}"
                ;;
        esac
        log "building ${service} (${K8S_IMAGE_TAG})"
        # shellcheck disable=SC2086
        docker build ${platform_arg} ${build_args} -f "$dockerfile" -t "swiftdrop/${service}:${K8S_IMAGE_TAG}" "${ROOT_DIR}" >/dev/null
    done
fi

if [ "$action" = "push" ] || [ "$action" = "all" ]; then
    for service in $services; do
        host_ref="${K8S_REGISTRY_HOST}/swiftdrop/${service}:${K8S_IMAGE_TAG}"
        cluster_ref="${K8S_REGISTRY_CLUSTER}/swiftdrop/${service}:${K8S_IMAGE_TAG}"
        docker tag "swiftdrop/${service}:${K8S_IMAGE_TAG}" "$host_ref"
        docker tag "swiftdrop/${service}:${K8S_IMAGE_TAG}" "$cluster_ref"
        log "pushing ${host_ref}"
        docker push "$host_ref" >/dev/null
    done
fi

log "image tag: ${K8S_IMAGE_TAG}"
log "cluster image prefix: ${K8S_REGISTRY_CLUSTER}/swiftdrop"
