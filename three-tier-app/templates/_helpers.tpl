{{/*
Name of the chart (can be overridden with nameOverride).
*/}}
{{- define "three-tier-app.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Full name used as the prefix of every resource name.
If the release name already contains the chart name, it is used as-is
(release "three-tier-app" -> "three-tier-app", not "three-tier-app-three-tier-app").
*/}}
{{- define "three-tier-app.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if contains $name .Release.Name }}
{{- .Release.Name | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Chart name and version, for the helm.sh/chart label.
*/}}
{{- define "three-tier-app.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Labels shared by every resource of this release.
*/}}
{{- define "three-tier-app.commonLabels" -}}
helm.sh/chart: {{ include "three-tier-app.chart" . }}
app.kubernetes.io/name: {{ include "three-tier-app.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/*
Selector labels for one tier. Call with:
  include "three-tier-app.selectorLabels" (dict "ctx" $ "role" "backend")
The "role" label is what the NetworkPolicy matches on.
*/}}
{{- define "three-tier-app.selectorLabels" -}}
app.kubernetes.io/name: {{ include "three-tier-app.name" .ctx }}
app.kubernetes.io/instance: {{ .ctx.Release.Name }}
app.kubernetes.io/component: {{ .role }}
role: {{ .role }}
{{- end }}

{{/*
All labels for one tier: common labels plus the tier's component and role.
*/}}
{{- define "three-tier-app.labels" -}}
{{ include "three-tier-app.commonLabels" .ctx }}
app.kubernetes.io/component: {{ .role }}
role: {{ .role }}
{{- end }}

{{/*
Resource names for each tier.
*/}}
{{- define "three-tier-app.databaseName" -}}
{{- printf "%s-postgres" (include "three-tier-app.fullname" .) | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "three-tier-app.backendName" -}}
{{- printf "%s-backend" (include "three-tier-app.fullname" .) | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "three-tier-app.frontendName" -}}
{{- printf "%s-frontend" (include "three-tier-app.fullname" .) | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "three-tier-app.secretName" -}}
{{- printf "%s-db-credentials" (include "three-tier-app.fullname" .) | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "three-tier-app.stripApiMiddlewareName" -}}
{{- printf "%s-strip-api" (include "three-tier-app.fullname" .) | trunc 63 | trimSuffix "-" }}
{{- end }}
