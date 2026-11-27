# Migration runner image for Kubernetes Jobs.
#
# The golang-migrate CLI is copied into a current Alpine runtime instead of using
# the older Alpine release from the upstream image, so OS packages in the
# migration Job are patched. Migrations and the runner script are baked in so the
# Job never depends on a host bind mount or a ConfigMap size limit.
FROM migrate/migrate:v4.18.3 AS migrate

FROM alpine:3.22

RUN apk upgrade --no-cache \
    && apk add --no-cache ca-certificates

COPY --from=migrate /usr/local/bin/migrate /usr/local/bin/migrate
COPY migrations /migrations
COPY scripts/migrate.sh /usr/local/bin/migrate-all

RUN chmod 0555 /usr/local/bin/migrate /usr/local/bin/migrate-all

USER 65532:65532
ENTRYPOINT ["/usr/local/bin/migrate-all"]
