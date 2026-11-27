# Migration runner image for Kubernetes Jobs.
#
# The golang-migrate CLI, every service's versioned migrations and the shared
# runner script are baked into one immutable image so the migration Job does not
# depend on a host bind mount or a ConfigMap size limit. Build from the
# repository root:
#
#   docker build -f infra/docker/migrations.Dockerfile -t swiftdrop/migrations:<tag> .
FROM migrate/migrate:v4.18.3

COPY migrations /migrations
COPY scripts/migrate.sh /usr/local/bin/migrate-all

RUN chmod 0555 /usr/local/bin/migrate-all

USER 65532:65532
ENTRYPOINT ["/usr/local/bin/migrate-all"]
