# Migration runner image for Kubernetes Jobs.
#
# The golang-migrate CLI is compiled here with the repository's Go toolchain
# instead of copying the prebuilt binary from the upstream image, so the CLI
# carries the same patched Go standard library as the application services.
# Migrations and the runner script are baked in so the Job never depends on a
# host bind mount or a ConfigMap size limit.
FROM golang:1.27.4-alpine AS build

RUN CGO_ENABLED=0 GOBIN=/out go install -tags postgres \
    github.com/golang-migrate/migrate/v4/cmd/migrate@v4.20.1

FROM alpine:3.22

RUN apk upgrade --no-cache \
    && apk add --no-cache ca-certificates

COPY --from=build /out/migrate /usr/local/bin/migrate
COPY migrations /migrations
COPY scripts/migrate.sh /usr/local/bin/migrate-all

RUN chmod 0555 /usr/local/bin/migrate /usr/local/bin/migrate-all

USER 65532:65532
ENTRYPOINT ["/usr/local/bin/migrate-all"]
