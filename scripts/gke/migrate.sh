#!/bin/sh
# Run the versioned database migrations against the in-cluster PostgreSQL in the
# GKE development environment. This is a pre-sync release step: the application
# cannot become Ready before the schema exists, so Argo CD's PostSync hook would
# deadlock on a fresh database.
set -eu
. "$(dirname "$0")/lib.sh"

require_cmd kubectl
require_gke_context

tag=${IMAGE_TAG:-$(sed -n 's/^[[:space:]]*tag:[[:space:]]*"\{0,1\}\([^"[:space:]]*\)"\{0,1\}/\1/p' "${ROOT_DIR}/helm/environments/values-gke-dev.yaml" | head -1)}
[ -n "$tag" ] || die "could not resolve the image tag"
[ "$tag" != "bootstrap" ] || die "the GKE image tag is still bootstrap"

job="swiftdrop-migrate-$(printf '%s' "$tag" | tr '[:upper:]' '[:lower:]' | tr -c 'a-z0-9-' '-' | cut -c1-30)"
kubectl -n "$K8S_NAMESPACE" delete job "$job" --ignore-not-found >/dev/null 2>&1 || true

cat <<YAML | kubectl apply -f -
apiVersion: batch/v1
kind: Job
metadata:
  name: ${job}
  namespace: ${K8S_NAMESPACE}
  labels:
    app.kubernetes.io/name: swiftdrop
    app.kubernetes.io/instance: swiftdrop
    app.kubernetes.io/component: migrations
    swiftdrop.io/managed: "true"
spec:
  backoffLimit: 5
  activeDeadlineSeconds: 600
  template:
    metadata:
      labels:
        app.kubernetes.io/name: swiftdrop
        app.kubernetes.io/instance: swiftdrop
        app.kubernetes.io/component: migrations
    spec:
      restartPolicy: OnFailure
      automountServiceAccountToken: false
      securityContext:
        runAsNonRoot: true
        runAsUser: 65532
        runAsGroup: 65532
        seccompProfile: {type: RuntimeDefault}
      initContainers:
        - name: wait-for-database
          image: postgres:16-alpine
          command:
            - sh
            - -ec
            - |
              i=0
              until pg_isready -q -d "\$DATABASE_URL"; do
                i=\$((i + 1)); [ "\$i" -ge 60 ] && exit 1; sleep 2
              done
          env:
            - name: DATABASE_URL
              valueFrom:
                secretKeyRef:
                  name: ${K8S_SECRET_NAME}
                  key: DATABASE_URL_DIRECT
          securityContext:
            allowPrivilegeEscalation: false
            readOnlyRootFilesystem: true
            capabilities: {drop: ["ALL"]}
        # A fresh external database has no baseline bootstrap function; the
        # local Compose init script normally creates it. Apply it idempotently
        # before the versioned migrations that reference it.
        - name: bootstrap-shared-functions
          image: postgres:16-alpine
          command:
            - sh
            - -ec
            - |
              psql "\$DATABASE_URL" -v ON_ERROR_STOP=1 -c "CREATE OR REPLACE FUNCTION public.set_updated_at() RETURNS trigger AS 'BEGIN NEW.updated_at := now(); RETURN NEW; END;' LANGUAGE plpgsql;"
          env:
            - name: DATABASE_URL
              valueFrom:
                secretKeyRef:
                  name: ${K8S_SECRET_NAME}
                  key: DATABASE_URL_DIRECT
          securityContext:
            allowPrivilegeEscalation: false
            readOnlyRootFilesystem: true
            capabilities: {drop: ["ALL"]}
      containers:
        - name: migrate
          image: ${REGISTRY}/migrations:${tag}
          args: ["up"]
          env:
            - name: APP_ENV
              value: staging
            - name: DATABASE_URL
              valueFrom:
                secretKeyRef:
                  name: ${K8S_SECRET_NAME}
                  key: DATABASE_URL_DIRECT
          securityContext:
            allowPrivilegeEscalation: false
            readOnlyRootFilesystem: true
            capabilities: {drop: ["ALL"]}
          volumeMounts:
            - {name: tmp, mountPath: /tmp}
      volumes:
        - name: tmp
          emptyDir: {}
YAML

kubectl -n "$K8S_NAMESPACE" wait --for=condition=complete "job/$job" --timeout=600s
kubectl -n "$K8S_NAMESPACE" logs "job/$job" --tail=30
