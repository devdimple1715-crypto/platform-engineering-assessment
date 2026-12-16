{{- define "tenant.labels" -}}
app.kubernetes.io/managed-by: argocd
platform.example.io/tenant: {{ .Values.name }}
platform.example.io/cost-center: {{ .Values.costCenter }}
platform.example.io/tier: {{ .Values.tier }}
platform.example.io/compliance: {{ .Values.compliance }}
{{- end -}}
