# Cross-compiled Go runtime image for GKE.
#
# The Go binary is built on the workstation for linux/amd64, then copied into a
# minimal amd64 Alpine image. This avoids running the Go compiler under QEMU on
# Apple Silicon while keeping the same non-root uid/gid and CA/timezone data as
# the main go.Dockerfile image.
FROM alpine:3.22

RUN apk upgrade --no-cache \
    && apk add --no-cache ca-certificates tzdata

COPY service /usr/local/bin/service

USER 100:101
ENTRYPOINT ["/usr/local/bin/service"]
