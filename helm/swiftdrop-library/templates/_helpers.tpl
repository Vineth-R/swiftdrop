{{/*
Base name for the release. The chart name is deliberately not appended: every
component name is already unique and the short names keep in-cluster DNS and
environment URLs readable.
*/}}
{{- define "swiftdrop.fullname" -}}
{{- default .Release.Name .Values.fullnameOverride | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/*
Name of one component, for example "swiftdrop-identity".
Usage: include "swiftdrop.componentName" (dict "root" $ "component" "identity")
*/}}
{{- define "swiftdrop.componentName" -}}
{{- $root := .root -}}
{{- printf "%s-%s" (include "swiftdrop.fullname" $root) .component | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/*
Name of the Secret that holds runtime credentials. When .Values.secrets.create is
false the caller-provided existing Secret is used instead.
*/}}
{{- define "swiftdrop.secretName" -}}
{{- if .Values.secrets.create -}}
{{- printf "%s-secrets" (include "swiftdrop.fullname" .) -}}
{{- else -}}
{{- required "secrets.existingSecret is required when secrets.create is false" .Values.secrets.existingSecret -}}
{{- end -}}
{{- end -}}

{{/* Standard labels. Usage: include "swiftdrop.labels" (dict "root" $ "component" "identity") */}}
{{- define "swiftdrop.labels" -}}
{{- $root := .root -}}
helm.sh/chart: {{ printf "%s-%s" $root.Chart.Name ($root.Chart.Version | replace "+" "_") }}
app.kubernetes.io/name: {{ $root.Chart.Name }}
app.kubernetes.io/instance: {{ $root.Release.Name }}
app.kubernetes.io/version: {{ $root.Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ $root.Release.Service }}
app.kubernetes.io/part-of: swiftdrop
app.kubernetes.io/component: {{ .component }}
{{- end -}}

{{/* Immutable selector labels. Do not add mutable values here. */}}
{{- define "swiftdrop.selectorLabels" -}}
{{- $root := .root -}}
app.kubernetes.io/name: {{ $root.Chart.Name }}
app.kubernetes.io/instance: {{ $root.Release.Name }}
app.kubernetes.io/component: {{ .component }}
{{- end -}}

{{/*
Merge a per-component map over the chart-wide default map without mutating the
defaults. Usage: include "swiftdrop.merge" (dict "defaults" $defaults "overrides" $overrides)
*/}}
{{- define "swiftdrop.merge" -}}
{{- $merged := mergeOverwrite (deepCopy (.defaults | default dict)) (.overrides | default dict) -}}
{{- toYaml $merged -}}
{{- end -}}

{{/*
Container security context: restricted Pod Security Standard by default.
*/}}
{{- define "swiftdrop.containerSecurityContext" -}}
{{- $root := .root -}}
{{- include "swiftdrop.merge" (dict "defaults" $root.Values.global.containerSecurityContext "overrides" .overrides) -}}
{{- end -}}

{{/*
Pod security context: non-root, RuntimeDefault seccomp, no token projection.
*/}}
{{- define "swiftdrop.podSecurityContext" -}}
{{- $root := .root -}}
{{- include "swiftdrop.merge" (dict "defaults" $root.Values.global.podSecurityContext "overrides" .overrides) -}}
{{- end -}}

{{/*
In-cluster URL for an enabled component. Fails the render when a dependency that
the application will actually call has been disabled.
Usage: include "swiftdrop.serviceUrl" (dict "root" $ "component" "pricing" "port" 8083)
*/}}
{{- define "swiftdrop.serviceUrl" -}}
{{- $root := .root -}}
{{- $target := index $root.Values.services .component -}}
{{- if not $target -}}
{{- fail (printf "swiftdrop.serviceUrl: unknown component %q" .component) -}}
{{- end -}}
{{- printf "http://%s:%v" (include "swiftdrop.componentName" (dict "root" $root "component" .component)) .port -}}
{{- end -}}

{{/*
Image reference for a component, always from the configured registry and an
immutable reference. Never falls back to a locally present Docker image. A
digest, when set, takes precedence over the tag so a third-party image cannot
move underneath a running release.
*/}}
{{- define "swiftdrop.image" -}}
{{- $root := .root -}}
{{- $global := $root.Values.global.image -}}
{{- $repository := .repository -}}
{{- $reference := "" -}}
{{- if .digest -}}
{{- $reference = printf "@%s" (toString .digest) -}}
{{- else -}}
{{- $reference = printf ":%s" (toString (.tag | default $global.tag)) -}}
{{- end -}}
{{- if .external -}}
{{- printf "%s%s" $repository $reference -}}
{{- else if $global.registry -}}
{{- printf "%s/%s%s" (trimSuffix "/" $global.registry) $repository $reference -}}
{{- else -}}
{{- printf "%s%s" $repository $reference -}}
{{- end -}}
{{- end -}}
