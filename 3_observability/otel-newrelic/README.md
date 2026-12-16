# Observability: OpenTelemetry → New Relic (EU)

| Path | What |
|------|------|
| [`collector/`](collector) | Collector configs: `agent.yaml` (DaemonSet), `cluster.yaml` (singleton), `gateway.yaml` (StatefulSet). Validated with `otelcol-contrib validate`. |
| [`manifests/`](manifests) | Kustomize bundle deployed by ArgoCD: namespace, RBAC, ExternalSecret (NR keys), DaemonSet, Deployment, StatefulSet + HPA/PDB, NetworkPolicies. |
| [`dashboards/`](dashboards) | Importable New Relic dashboards (JSON) + `generate.py`: Platform overview, Tenant view, CI/CD & DORA, Cost & utilisation. |
| [`alerts/terraform/`](alerts/terraform) | New Relic as code: dashboards, per-tenant workloads, SLOs, burn-rate alerts, policies, routing. |
| [`pipeline-metrics/`](pipeline-metrics) | CI emitter: GitHub Actions run → OTLP metrics + log (duration, queue time, result, lead time). |
| [`SLI_SLO.md`](SLI_SLO.md) | SLO catalogue, error-budget policy, burn-rate design. |
| [`MONITORING_STRATEGY.md`](MONITORING_STRATEGY.md) | Golden signals, KPIs, tenant isolation in telemetry, alert routing, retention & cost control. |

## Deploy

1. Store the ingest keys in AWS Secrets Manager. They never go in Git:
   ```bash
   aws secretsmanager create-secret --name platform/newrelic/ingest-keys \
     --secret-string '{"shared":"<INGEST-LICENSE-KEY>","pci":"<PCI-ACCOUNT-INGEST-KEY>"}'
   ```
2. ArgoCD syncs `manifests/` through the `otel-newrelic` Application (`2_infrastructure/k8s/platform/observability/application.yaml`).
3. Create the New Relic objects:
   ```bash
   cd alerts/terraform
   export NEW_RELIC_API_KEY=NRAK-...  TF_VAR_platform_webhook_url=https://...
   terraform init && terraform plan
   ```
4. Instrument apps: set `OTEL_EXPORTER_OTLP_ENDPOINT=http://otel-agent.observability:4317` (the platform Helm library chart sets it). Apps don't need to set `tenant.id`; the collectors add it.

## Import a dashboard manually

In New Relic: Dashboards → Import dashboard → paste a JSON file. First replace `1234567` with your account ID.
