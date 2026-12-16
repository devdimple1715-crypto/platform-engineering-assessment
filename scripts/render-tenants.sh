#!/usr/bin/env bash
# Render the tenant chart for every onboarding file -> 2_infrastructure/k8s/rendered/
# (exactly what ArgoCD will apply). Used by CI for schema + kubeconform validation.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VALUES="$ROOT/2_infrastructure/k8s/values/platform-values-prod.yaml"
CHART="$ROOT/2_infrastructure/k8s/charts/tenant"
OUT="$ROOT/2_infrastructure/k8s/rendered"
mkdir -p "$OUT"
for f in "$ROOT"/2_infrastructure/tenants/*.yaml; do
  t="$(basename "$f" .yaml)"
  helm template "tenant-$t" "$CHART" -f "$f" -f "$VALUES" > "$OUT/$t.yaml"
  echo "rendered $t -> ${OUT#"$ROOT"/}/$t.yaml"
done
