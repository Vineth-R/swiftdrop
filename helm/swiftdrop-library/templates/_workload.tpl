{{/*
Environment for one application container.

Secrets are referenced key-by-key instead of envFrom so a compromised workload
(e.g. the public web frontend) never receives credentials it does not use.
*/}}
{{- define "swiftdrop.env" -}}
{{- $root := .root -}}
{{- $svc := .service -}}
{{- $secretName := include "swiftdrop.secretName" $root -}}
- name: PORT
  value: {{ $svc.port | quote }}
{{- if $svc.needsDatabase }}
- name: DATABASE_URL
  valueFrom:
    secretKeyRef:
      name: {{ $secretName }}
      key: DATABASE_URL
{{- end }}
{{- if $svc.needsRabbitMQ }}
- name: RABBITMQ_URL
  valueFrom:
    secretKeyRef:
      name: {{ $secretName }}
      key: RABBITMQ_URL
{{- end }}
{{- if $svc.needsJWT }}
- name: JWT_ACCESS_SECRET
  valueFrom:
    secretKeyRef:
      name: {{ $secretName }}
      key: JWT_ACCESS_SECRET
{{- end }}
{{- if $svc.needsRefreshSecret }}
- name: JWT_REFRESH_SECRET
  valueFrom:
    secretKeyRef:
      name: {{ $secretName }}
      key: JWT_REFRESH_SECRET
{{- end }}
{{- if $svc.needsInternalToken }}
- name: INTERNAL_TOKEN
  valueFrom:
    secretKeyRef:
      name: {{ $secretName }}
      key: INTERNAL_TOKEN
{{- end }}
{{- if $svc.needsSMTP }}
{{- if $root.Values.global.smtp.fromSecret }}
# The whole SMTP configuration comes from the Secret (GKE + Secret Manager), so
# a personal sender address never has to appear in committed values.
{{- range $key := (list "SMTP_HOST" "SMTP_PORT" "SMTP_USER" "SMTP_PASSWORD" "SMTP_FROM" "SMTP_FROM_NAME" "SMTP_REPLY_TO" "SMTP_SECURE" "SUPPORT_EMAIL") }}
- name: {{ $key }}
  valueFrom:
    secretKeyRef:
      name: {{ $secretName }}
      key: {{ $key }}
      optional: true
{{- end }}
{{- else }}
- name: SMTP_PASSWORD
  valueFrom:
    secretKeyRef:
      name: {{ $secretName }}
      key: SMTP_PASSWORD
      optional: true
{{- end }}
{{- end }}
{{- if $svc.needsProofStorage }}
- name: STORAGE_ACCESS_KEY_ID
  valueFrom:
    secretKeyRef:
      name: {{ $secretName }}
      key: STORAGE_ACCESS_KEY_ID
      optional: true
- name: STORAGE_SECRET_ACCESS_KEY
  valueFrom:
    secretKeyRef:
      name: {{ $secretName }}
      key: STORAGE_SECRET_ACCESS_KEY
      optional: true
{{- end }}
{{- range $key, $value := $svc.env }}
- name: {{ $key }}
  value: {{ $value | toString | quote }}
{{- end }}
{{- range $key := $svc.secretEnv }}
- name: {{ $key }}
  valueFrom:
    secretKeyRef:
      name: {{ $secretName }}
      key: {{ $key }}
      optional: true
{{- end }}
{{- end -}}

{{/*
SMTP host: the bundled Mailpit service when enabled, otherwise the configured
external host.
*/}}
{{- define "swiftdrop.smtpHost" -}}
{{- if and .Values.mailpit.enabled (not .Values.global.smtp.host) -}}
{{- include "swiftdrop.componentName" (dict "root" . "component" "mailpit") -}}
{{- else if .Values.global.smtp.host -}}
{{- .Values.global.smtp.host -}}
{{- else -}}
{{- fail "global.smtp.host is required when mailpit.enabled is false" -}}
{{- end -}}
{{- end -}}

{{/*
Render one HTTP probe. Settings come from the merged probe map.
Usage: include "swiftdrop.httpProbe" (dict "probe" $probe)
*/}}
{{- define "swiftdrop.httpProbe" -}}
httpGet:
  path: {{ .probe.path }}
  port: http
periodSeconds: {{ .probe.periodSeconds }}
timeoutSeconds: {{ .probe.timeoutSeconds }}
failureThreshold: {{ .probe.failureThreshold }}
{{- if .probe.initialDelaySeconds }}
initialDelaySeconds: {{ .probe.initialDelaySeconds }}
{{- end }}
{{- if .probe.successThreshold }}
successThreshold: {{ .probe.successThreshold }}
{{- end }}
{{- end -}}

{{/*
One stateless workload: Deployment + Service. Used by the Go services, the web
frontend and the nginx gateway.
Usage: include "swiftdrop.deployment" (dict "root" $ "component" "identity" "service" $svc)
*/}}
{{- define "swiftdrop.deployment" -}}
{{- $root := .root -}}
{{- $name := .component -}}
{{- $svc := .service -}}
{{- $kind := .kind | default "Deployment" -}}
{{- $isRollout := eq $kind "Rollout" -}}
{{- $componentName := include "swiftdrop.componentName" (dict "root" $root "component" $name) -}}
{{- $probes := $svc.probes | default dict -}}
{{- $probeDefaults := $root.Values.global.probes -}}
{{- $startup := mergeOverwrite (deepCopy $probeDefaults.startup) (get $probes "startup" | default dict) -}}
{{- $readiness := mergeOverwrite (deepCopy $probeDefaults.readiness) (get $probes "readiness" | default dict) -}}
{{- $liveness := mergeOverwrite (deepCopy $probeDefaults.liveness) (get $probes "liveness" | default dict) -}}
{{- $probesEnabled := $svc.probesEnabled | default true -}}
apiVersion: {{ if $isRollout }}argoproj.io/v1alpha1{{ else }}apps/v1{{ end }}
kind: {{ $kind }}
metadata:
  name: {{ $componentName }}
  labels:
    {{- include "swiftdrop.labels" (dict "root" $root "component" $name) | nindent 4 }}
spec:
  replicas: {{ $svc.replicas | default 1 }}
  revisionHistoryLimit: {{ $root.Values.global.revisionHistoryLimit }}
  {{- if $isRollout }}
  strategy:
    canary:
      stableService: {{ $componentName }}
      canaryService: {{ printf "%s-canary" $componentName }}
      trafficRouting:
        plugins:
          argoproj-labs/gatewayAPI:
            httpRoute: {{ printf "%s-public" (include "swiftdrop.fullname" $root) }}
            namespace: {{ $root.Release.Namespace }}
      steps:
        - setWeight: 10
        - pause: {duration: 60s}
        - setWeight: 25
        - pause: {duration: 60s}
        - setWeight: 50
        - pause: {duration: 60s}
        - setWeight: 100
      analysis:
        templates:
          - templateName: {{ printf "%s-gateway-health" (include "swiftdrop.fullname" $root) }}
        startingStep: 1
  {{- else if $svc.strategy }}
  strategy:
    {{- toYaml $svc.strategy | nindent 4 }}
  {{- else }}
  strategy:
    type: RollingUpdate
    rollingUpdate:
      maxUnavailable: 0
      maxSurge: 1
  {{- end }}
  selector:
    matchLabels:
      {{- include "swiftdrop.selectorLabels" (dict "root" $root "component" $name) | nindent 6 }}
  template:
    metadata:
      labels:
        {{- include "swiftdrop.selectorLabels" (dict "root" $root "component" $name) | nindent 8 }}
        {{- with $svc.podLabels }}
        {{- toYaml . | nindent 8 }}
        {{- end }}
      annotations:
        {{- if eq $name "gateway" }}
        checksum/gateway-config: {{ include (print $root.Template.BasePath "/gateway-configmap.yaml") $root | sha256sum }}
        {{- else if eq $svc.runtime "go" }}
        checksum/config: {{ include (print $root.Template.BasePath "/configmap.yaml") $root | sha256sum }}
        checksum/secret: {{ include (print $root.Template.BasePath "/secret.yaml") $root | sha256sum }}
        {{- end }}
    spec:
      automountServiceAccountToken: false
      enableServiceLinks: false
      terminationGracePeriodSeconds: {{ $svc.terminationGracePeriodSeconds | default 30 }}
      {{- with $root.Values.global.imagePullSecrets }}
      imagePullSecrets:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      securityContext:
        {{- include "swiftdrop.podSecurityContext" (dict "root" $root "overrides" $svc.podSecurityContext) | nindent 8 }}
      {{- if or $svc.needsDatabase $svc.needsRabbitMQ }}
      initContainers:
        {{- if and $svc.needsDatabase (not $root.Values.global.database.external) }}
        # Bounded wait for the database. Compose used depends_on; Kubernetes
        # has no startup ordering, and a process that fails on a cold database
        # would otherwise crash-loop. 60 attempts x 2s, then the pod restarts.
        # An external database (Neon/Cloud SQL) is reachable without a local
        # Service, so it uses the service's own reconnect behaviour instead.
        - name: wait-for-postgres
          image: "{{ $root.Values.postgres.image.repository }}:{{ $root.Values.postgres.image.tag }}"
          imagePullPolicy: {{ $root.Values.postgres.image.pullPolicy }}
          command:
            - sh
            - -ec
            - |
              i=0
              until pg_isready -q -h "{{ include "swiftdrop.componentName" (dict "root" $root "component" "postgres") }}" -p {{ $root.Values.postgres.port }} -U {{ $root.Values.global.database.user }} -d {{ $root.Values.global.database.name }}; do
                i=$((i + 1))
                if [ "$i" -ge 60 ]; then
                  echo "postgres did not become ready in time" >&2
                  exit 1
                fi
                sleep 2
              done
          env:
            - name: PGPASSWORD
              valueFrom:
                secretKeyRef:
                  name: {{ include "swiftdrop.secretName" $root }}
                  key: POSTGRES_PASSWORD
          securityContext:
            runAsNonRoot: true
            runAsUser: 70
            runAsGroup: 70
            allowPrivilegeEscalation: false
            readOnlyRootFilesystem: true
            capabilities:
              drop:
                - ALL
        {{- end }}
        {{- if $svc.needsRabbitMQ }}
        - name: wait-for-rabbitmq
          image: "{{ $root.Values.global.initContainers.tcpImage.repository }}:{{ $root.Values.global.initContainers.tcpImage.tag }}"
          imagePullPolicy: IfNotPresent
          command:
            - sh
            - -ec
            - |
              i=0
              until nc -z "{{ include "swiftdrop.componentName" (dict "root" $root "component" "rabbitmq") }}" {{ $root.Values.rabbitmq.port }}; do
                i=$((i + 1))
                if [ "$i" -ge 60 ]; then
                  echo "rabbitmq did not become ready in time" >&2
                  exit 1
                fi
                sleep 2
              done
          securityContext:
            runAsNonRoot: true
            runAsUser: 100
            runAsGroup: 101
            allowPrivilegeEscalation: false
            readOnlyRootFilesystem: true
            capabilities:
              drop:
                - ALL
        {{- end }}
      {{- end }}
      {{- with $svc.nodeSelector }}
      nodeSelector:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      {{- with $svc.tolerations }}
      tolerations:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      {{- with $svc.affinity }}
      affinity:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      containers:
        - name: {{ $name }}
          image: {{ include "swiftdrop.image" (dict "root" $root "repository" $svc.image.repository "tag" ($svc.image.tag | default $root.Values.global.image.tag) "digest" ($svc.image.digest | default "") "external" ($svc.image.external | default false)) }}
          imagePullPolicy: {{ $root.Values.global.image.pullPolicy }}
          ports:
            - name: http
              containerPort: {{ $svc.port }}
              protocol: TCP
          {{- if eq $svc.runtime "go" }}
          envFrom:
            - configMapRef:
                name: {{ printf "%s-config" (include "swiftdrop.fullname" $root) }}
          {{- end }}
          env:
            {{- include "swiftdrop.env" (dict "root" $root "service" $svc) | nindent 12 }}
          resources:
            {{- toYaml $svc.resources | nindent 12 }}
          securityContext:
            {{- include "swiftdrop.containerSecurityContext" (dict "root" $root "overrides" $svc.containerSecurityContext) | nindent 12 }}
          {{- $preStop := $svc.preStopSleepSeconds | default $root.Values.global.preStopSleepSeconds }}
          {{- if $preStop }}
          lifecycle:
            preStop:
              exec:
                command: ["/bin/sh", "-c", "sleep {{ $preStop }}"]
          {{- end }}
          {{- if $probesEnabled }}
          startupProbe:
            {{- include "swiftdrop.httpProbe" (dict "probe" (merge (dict "path" ($svc.startupPath | default "/health")) $startup)) | nindent 12 }}
          readinessProbe:
            {{- include "swiftdrop.httpProbe" (dict "probe" (merge (dict "path" ($svc.readinessPath | default "/ready")) $readiness)) | nindent 12 }}
          livenessProbe:
            {{- include "swiftdrop.httpProbe" (dict "probe" (merge (dict "path" ($svc.livenessPath | default "/health")) $liveness)) | nindent 12 }}
          {{- end }}
          {{- if $svc.volumes }}
          volumeMounts:
            {{- range $svc.volumes }}
            - name: {{ .name }}
              mountPath: {{ .mountPath }}
              {{- if .subPath }}
              subPath: {{ .subPath }}
              {{- end }}
              {{- if .readOnly }}
              readOnly: true
              {{- end }}
            {{- end }}
          {{- end }}
      {{- if $svc.volumes }}
      volumes:
        {{- range $svc.volumes }}
        {{- if eq .type "pvc" }}
        - name: {{ .name }}
          persistentVolumeClaim:
            claimName: {{ printf "%s-%s" $componentName .name | trunc 63 | trimSuffix "-" }}
        {{- else if eq .type "configMap" }}
        - name: {{ .name }}
          configMap:
            name: {{ printf "%s-%s" (include "swiftdrop.fullname" $root) .configMap }}
        {{- else }}
        - name: {{ .name }}
          emptyDir:
            {{- if .sizeLimit }}
            sizeLimit: {{ .sizeLimit }}
            {{- end }}
        {{- end }}
        {{- end }}
      {{- end }}
{{- end -}}

{{/* One ClusterIP/NodePort Service for a workload. */}}
{{- define "swiftdrop.service" -}}
{{- $root := .root -}}
{{- $name := .component -}}
{{- $svc := .service -}}
{{- $svcService := $svc.service | default dict -}}
{{- $componentName := include "swiftdrop.componentName" (dict "root" $root "component" $name) -}}
apiVersion: v1
kind: Service
metadata:
  name: {{ $componentName }}
  labels:
    {{- include "swiftdrop.labels" (dict "root" $root "component" $name) | nindent 4 }}
  {{- with $svcService.annotations }}
  annotations:
    {{- toYaml . | nindent 4 }}
  {{- end }}
spec:
  type: {{ $svcService.type | default "ClusterIP" }}
  ports:
    - name: http
      port: {{ $svcService.port | default $svc.port }}
      targetPort: http
      protocol: TCP
      appProtocol: {{ $svcService.appProtocol | default "http" }}
  selector:
    {{- include "swiftdrop.selectorLabels" (dict "root" $root "component" $name) | nindent 4 }}
{{- end -}}

{{/* One PersistentVolumeClaim for a component volume. */}}
{{- define "swiftdrop.pvc" -}}
{{- $root := .root -}}
{{- $componentName := include "swiftdrop.componentName" (dict "root" $root "component" .component) -}}
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: {{ printf "%s-%s" $componentName .volume.name | trunc 63 | trimSuffix "-" }}
  labels:
    {{- include "swiftdrop.labels" (dict "root" $root "component" .component) | nindent 4 }}
spec:
  accessModes:
    {{- toYaml (.volume.accessModes | default (list "ReadWriteOnce")) | nindent 4 }}
  {{- if or .volume.storageClass $root.Values.global.storage.className }}
  storageClassName: {{ .volume.storageClass | default $root.Values.global.storage.className }}
  {{- end }}
  resources:
    requests:
      storage: {{ .volume.size | default "1Gi" }}
{{- end -}}
