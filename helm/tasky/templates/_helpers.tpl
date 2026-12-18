{{- define "tasky.labels" -}}
app.kubernetes.io/part-of: tasky
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
helm.sh/chart: {{ .Chart.Name }}-{{ .Chart.Version }}
tasky/environment: {{ .Values.environment | default "local" }}
{{- end -}}

{{- define "tasky.name" -}}
{{ .root.Release.Name }}-{{ .component }}
{{- end -}}


{{/* Image reference. Binary Authorization verifies attestations by digest, so CI pins digests on GKE. */}}
{{- define "tasky.image" -}}
{{- if .image.digest -}}
{{ .image.repository }}@{{ .image.digest }}
{{- else -}}
{{ .image.repository }}:{{ .root.Values.image.tag }}
{{- end -}}
{{- end -}}
