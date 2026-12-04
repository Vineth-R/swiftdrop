{{/*
Guard rails that must fail the render instead of producing a broken release.
*/}}
{{- define "swiftdrop.validate" -}}
{{- $ := . -}}
{{- if not (has .Values.global.appEnv (list "development" "staging" "production")) -}}
{{- fail (printf "global.appEnv must be development, staging or production (got %q)" .Values.global.appEnv) -}}
{{- end -}}
{{- if not .Values.global.image.registry -}}
{{- fail "global.image.registry is required: images must come from an explicit registry, never from implicit local Docker images" -}}
{{- end -}}
{{- if or (eq (toString .Values.global.image.tag) "latest") (eq (toString .Values.global.image.tag) "") -}}
{{- fail "global.image.tag must be an immutable tag, not empty or latest" -}}
{{- end -}}
{{- if .Values.secrets.create -}}
{{- range $key := list "postgresPassword" "rabbitmqPassword" "jwtAccessSecret" "jwtRefreshSecret" "internalToken" -}}
{{- if not (index $.Values.secrets $key) -}}
{{- fail (printf "secrets.%s is required when secrets.create is true (supply a gitignored values file)" $key) -}}
{{- end -}}
{{- end -}}
{{- range $key := list "postgresPassword" "rabbitmqPassword" -}}
{{- if regexMatch "[@:/?#%\\[\\]]" (index $.Values.secrets $key) -}}
{{- fail (printf "secrets.%s contains characters that cannot be embedded in a URL; use a URL-safe secret" $key) -}}
{{- end -}}
{{- end -}}
{{- if and .Values.global.storage.provider (ne .Values.global.storage.provider "local") (not .Values.secrets.storageAccessKeyId) -}}
{{- fail "secrets.storageAccessKeyId is required for a non-local storage provider" -}}
{{- end -}}
{{- else if not .Values.secrets.existingSecret -}}
{{- fail "secrets.existingSecret is required when secrets.create is false" -}}
{{- end -}}
{{- if and (not .Values.postgres.enabled) (not .Values.global.database.external) (or .Values.services.identity.enabled .Values.services.parcel.enabled .Values.services.pricing.enabled .Values.services.merchant.enabled .Values.services.realtime.enabled (index .Values.services "notification-worker").enabled) -}}
{{- fail "postgres.enabled is false but a service requires a database (set global.database.external for a managed database)" -}}
{{- end -}}
{{- if and (not .Values.rabbitmq.enabled) (not .Values.global.rabbitmq.external) (or .Values.services.parcel.enabled .Values.services.merchant.enabled .Values.services.realtime.enabled (index .Values.services "notification-worker").enabled (index .Values.services "webhook-worker").enabled) -}}
{{- fail "rabbitmq.enabled is false but a service requires the broker (set global.rabbitmq.external for a managed broker)" -}}
{{- end -}}
{{- if and (not .Values.mailpit.enabled) (not .Values.global.smtp.host) (or .Values.services.identity.enabled .Values.services.merchant.enabled (index .Values.services "notification-worker").enabled) -}}
{{- fail "mailpit.enabled is false and global.smtp.host is empty but a service sends email" -}}
{{- end -}}
{{- if not .Values.services.gateway.enabled -}}
{{- fail "services.gateway.enabled must be true: it is the only external entry point" -}}
{{- end -}}
{{- if not (eq (toString .Values.services.gateway.port) "8080") -}}
{{- fail "services.gateway.port must stay 8080 to match the unprivileged nginx image" -}}
{{- end -}}
{{- if and .Values.autoscaling.enabled (not .Values.ingress.enabled) -}}
{{- fail "autoscaling requires ingress.enabled for external traffic" -}}
{{- end -}}
{{- end -}}
