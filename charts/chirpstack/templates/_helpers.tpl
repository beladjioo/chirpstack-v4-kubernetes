{{- define "chirpstack.fullname" -}}
{{- if contains .Chart.Name .Release.Name -}}
{{- .Release.Name | trunc 40 | trimSuffix "-" -}}
{{- else -}}
{{- printf "%s-%s" .Release.Name .Chart.Name | trunc 40 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}

{{/* Call the two below with (list $ "component"). */}}
{{- define "chirpstack.selector" -}}
app.kubernetes.io/name: chirpstack
app.kubernetes.io/instance: {{ (index . 0).Release.Name }}
app.kubernetes.io/component: {{ index . 1 }}
{{- end -}}

{{- define "chirpstack.labels" -}}
{{ include "chirpstack.selector" . }}
app.kubernetes.io/version: {{ (index . 0).Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ (index . 0).Release.Service }}
helm.sh/chart: {{ (index . 0).Chart.Name }}-{{ (index . 0).Chart.Version }}
{{- end -}}

{{- define "chirpstack.secretName" -}}
{{- .Values.existingSecret | default (include "chirpstack.fullname" .) -}}
{{- end -}}

{{- define "chirpstack.image" -}}
{{- printf "%s:%s" .Values.image.repository (.Values.image.tag | default .Chart.AppVersion) -}}
{{- end -}}

{{/* Host of a backing service: (list $ "postgresql"). */}}
{{- define "chirpstack.host" -}}
{{- $root := index . 0 -}}
{{- $name := index . 1 -}}
{{- $svc := index $root.Values $name -}}
{{- if $svc.enabled -}}
{{- printf "%s-%s" (include "chirpstack.fullname" $root) $name -}}
{{- else -}}
{{- required (printf "%s.host is required when %s.enabled is false" $name $name) $svc.host -}}
{{- end -}}
{{- end -}}

{{/* One password as an env entry: (list $ "ENV_NAME" "key"). */}}
{{- define "chirpstack.secretEnv" -}}
- name: {{ index . 1 }}
  valueFrom:
    secretKeyRef:
      name: {{ include "chirpstack.secretName" (index . 0) }}
      key: {{ index . 2 }}
{{- end -}}

{{- define "chirpstack.env" -}}
- name: MQTT_SERVER
  value: "tcp://{{ include "chirpstack.host" (list . "mosquitto") }}:{{ .Values.mosquitto.port }}"
{{ include "chirpstack.secretEnv" (list . "PG_PASSWORD" "postgresql-password") }}
{{ include "chirpstack.secretEnv" (list . "REDIS_PASSWORD" "redis-password") }}
{{ include "chirpstack.secretEnv" (list . "MQTT_PASSWORD" "mqtt-chirpstack-password") }}
{{ include "chirpstack.secretEnv" (list . "API_SECRET" "api-secret") }}
{{- end -}}

{{/* Pod settings shared by every workload: (list $ uid). */}}
{{- define "chirpstack.podSpec" -}}
{{- $root := index . 0 -}}
{{- $uid := index . 1 -}}
automountServiceAccountToken: false
enableServiceLinks: false
securityContext:
  runAsNonRoot: true
  runAsUser: {{ $uid }}
  runAsGroup: {{ $uid }}
  fsGroup: {{ $uid }}
  seccompProfile:
    type: RuntimeDefault
{{- with $root.Values.nodeSelector }}
nodeSelector:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with $root.Values.tolerations }}
tolerations:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- end -}}

{{- define "chirpstack.containerSecurity" -}}
allowPrivilegeEscalation: false
readOnlyRootFilesystem: true
capabilities:
  drop: [ALL]
{{- end -}}

{{- define "chirpstack.volumeClaim" -}}
accessModes: [ReadWriteOnce]
{{- with .storageClass }}
storageClassName: {{ . }}
{{- end }}
resources:
  requests:
    storage: {{ .size }}
{{- end -}}
