# Monitoring Strategy

## 1. Principles

| Principle | How it shows up |
|-----------|-----------------|
| **OpenTelemetry everywhere, vendor at the edge** | Apps, collectors and the CI emitter all speak OTLP; New Relic is just the exporter in the gateway. Switching vendor = changing one exporter. |
| **Tenant identity is not optional** | `tenant.id` is attached from the *namespace label* (set by the platform, immutable via Kyverno) by `k8sattributes`; the gateway guarantees it (`unattributed` fallback + alert). Tenants cannot spoof it. |
| **Alert on symptoms, dashboard the causes** | Pages come from SLO burn rates and a handful of platform symptoms; resource metrics live on dashboards. |
| **Owner gets the page** | Tenant policy → tenant channel, platform policy → platform on-call. No shared "everything" channel. |
| **Pay for signal, not noise** | Filtering, tail sampling, metric allow-lists and retention tiers are part of the design, not an afterthought. |

## 2. Collector topology

| Tier | Kind | Receivers | Key processors | Why |
|------|------|-----------|----------------|-----|
| **Agent** | DaemonSet | `otlp`, `kubeletstats`, `hostmetrics`, `filelog` | `memory_limiter`, `k8sattributes` (node-filtered), `resourcedetection`, `resource`, `batch` | Node-local collection and enrichment at the source; apps export to `otel-agent.observability:4317` (`internalTrafficPolicy: Local` → no cross-AZ bytes). |
| **Cluster** | Deployment ×1 | `k8s_cluster`, `k8sobjects` (events), `prometheus` (kube-state-metrics, Karpenter, ArgoCD, Kyverno) | `transform/tenant` | Cluster-wide receivers must be singletons or data is duplicated. |
| **Gateway** | StatefulSet ×3-12 (HPA) | `otlp`, `webhookevent` (ArgoCD) | `k8sattributes`, `transform` (tenant guarantee), `attributes` (PII scrub), `filter` (noise), `tail_sampling`, `batch`; connectors `count` (DORA) and `routing` (per-tenant export) | Single egress and policy point. A persistent queue on a PVC rides out New Relic or network outages. Traces arrive traceID-sharded from the agents' `loadbalancing` exporter, so tail sampling sees whole traces. |

Export uses `otlp/newrelic` to `https://otlp.eu01.nr-data.net:4317` (EU data residency, GDPR). The `api-key` header comes from `${env:NEW_RELIC_LICENSE_KEY}`. That env var is sourced from a Kubernetes Secret, which External Secrets creates from AWS Secrets Manager. No key exists in Git.

*Alternatives considered:*
- **New Relic Kubernetes integration (nri-bundle).** Richer out-of-the-box UI, but proprietary agents and no single place to enforce tenant tagging or sampling.
- **OpenTelemetry Operator CRDs.** A good next step; plain manifests were chosen so the config is explicit and validatable with `otelcol validate` in CI.

## 3. Golden signals (per tenant, per service)

| Signal | Primary metric (NRQL source) | Dashboard |
|--------|------------------------------|-----------|
| **Latency** | `percentile(duration.ms, 95)` on server `Span` | Overview, Tenant |
| **Traffic** | `rate(count(*), 1 minute)` on server `Span` | Overview, Tenant |
| **Errors** | `percentage(count(*), WHERE otel.status_code='ERROR' OR http.response.status_code >= 500)` | Overview, Tenant |
| **Saturation** | `k8s.pod.cpu_request_utilization`, `k8s.pod.memory_limit_utilization`, quota used/hard, pending pods | Tenant, Cost |

## 4. KPI catalogue

| Area | KPI | Definition | Target / use |
|------|-----|-----------|--------------|
| Reliability | Tenant API availability | SLO #1 | 99.9 % |
| Reliability | MTTR | avg `NrAiIncident.durationSeconds` on close | < 60 min (trend ↓) |
| Delivery (DORA) | Deployment frequency | successful `argocd.deployment` events / day / tenant | elite: on-demand (≥ 1/day) |
| Delivery (DORA) | Lead time for changes | commit timestamp → pipeline end on `main` (`cicd.change.lead_time`) | < 1 day |
| Delivery (DORA) | Change failure rate | failed / all `argocd.deployment` | < 15 % |
| Delivery | Pipeline success rate | `cicd.pipeline.result = success` share | > 90 % |
| Delivery | Pipeline duration p95 | `cicd.pipeline.run.duration` | < 15 min (SLO #3) |
| Delivery | Queue time p95 | `cicd.pipeline.run.queue_time` | < 2 min (runner capacity) |
| Efficiency | CPU request efficiency | usage / requests per tenant | > 50 % (right-sizing signal) |
| Efficiency | Spot share | spot nodes / all Karpenter nodes | > 60 % of tenant capacity |
| Efficiency | Cost per tenant (showback) | requested vCPU × blended rate | monthly review with teams |
| Platform | Onboarding lead time | tenant YAML PR open → namespace ready | < 1 h (self-service) |
| Platform | Policy violations | Kyverno `fail` results per tenant | trend ↓, zero for PCI |
| Observability | Unattributed telemetry | data points with `tenant.id = unattributed` | 0 |

## 5. How CI/CD metrics are produced

| Metric | Producer | Path |
|--------|----------|------|
| Build duration, queue time, result, lead time | [`pipeline-metrics/emit-pipeline-metrics.sh`](pipeline-metrics/emit-pipeline-metrics.sh), the last job of every pipeline ([reference workflow](../../2_infrastructure/ci-examples/tenant-service-pipeline.yml)) | GitHub API timings → OTLP/HTTP JSON (metrics + 1 log record) → New Relic EU |
| Deployment events (frequency, CFR) | ArgoCD notifications (`on-deployed`, `on-sync-failed`) | webhook → gateway `webhookevent` receiver → `transform/argocd` → `count/dora` connector (`cicd.deployments` metric) + log |
| Sync health | ArgoCD Prometheus metrics | cluster collector `prometheus` receiver |
| MTTR | New Relic incidents | `NrAiIncident` events (no extra plumbing) |

*Alternative:* the `githubreceiver` (contrib) can turn GitHub webhooks into CI/CD traces. That is worth adopting once it is stable; the emitter script works today with any CI, including CodeBuild via the same OTLP calls.

## 6. Tenant isolation in monitoring data

1. **Attribution.** Every signal carries `tenant.id`, `tenant.cost_center` and `tenant.compliance`, all derived from namespace labels.
2. **Partitioning by account.** The gateway's `routing` connector sends `tenant.compliance = pci` data to a **separate New Relic sub-account** (its own ingest key, retention, user access). Everyone else goes to the shared account.
3. **Scoped views.** There is one New Relic **workload** per tenant (`tags.tenant.id = '<tenant>'`). The Tenant view dashboard is driven by a `{{tenant}}` variable, and every query filters on `tenant.id`.
4. **Access.** Map each team's IdP group to a New Relic custom role scoped to its workload and account. For hard separation (PCI, or a team that requests it), use the dedicated sub-account. *Limitation:* in a shared account New Relic access control is account-level, not row-level, so tenants in the shared account can technically query each other's non-sensitive telemetry. We accept that for non-regulated data (internal teams, same company) and use sub-accounts wherever it is not acceptable.
5. **Data minimisation.** `attributes/scrub` removes auth headers, cookies and query strings, and hashes user identifiers and SQL text before export.
6. **Per-tenant data partitions.** For heavy log producers, add New Relic data partition rules (`Log_<tenant>`) on `tenant.id` to speed up queries and apply different retention.

## 7. Alert routing

| Policy | Conditions | Destination | Paging? |
|--------|-----------|-------------|---------|
| `platform` | telemetry export failures, gateway heartbeat lost, unattributed telemetry, nodes NotReady, Karpenter errors, cluster pending pods, ArgoCD sync failures, platform SLO burn | Platform on-call webhook (PagerDuty) | critical = page, warning = Slack |
| `tenant-<name>` | SLO fast/slow burn, error rate, quota > 85/95 %, crashlooping pods, memory near limit | Team webhook from `tenant_webhook_urls` (falls back to platform) | critical = page team |

Escalation: tenant critical issues unacknowledged after 15 min escalate to platform on-call (configured in PagerDuty, not New Relic). The break-glass role being assumed always pages platform (EventBridge rule in `iam-rbac`).

## 8. Data retention & cost control

| Lever | Setting | Effect (approx.) |
|-------|---------|------------------|
| Tail sampling | keep 100 % errors, 100 % > 1 s, 100 % PCI, **10 %** of the rest | ~80-85 % fewer spans |
| Filter | drop health-check / readiness / metrics spans and DEBUG/TRACE logs | removes the noisiest, least useful data |
| Metric allow-list | `metric_relabel_configs keep` on kube-state-metrics, Karpenter, ArgoCD, Kyverno | ~70 % fewer KSM series |
| Collection intervals | kubeletstats 30 s, hostmetrics 60 s, cluster 30 s | proportional to DPM |
| Log hygiene | JSON-structured logs, INFO+ only, no own-collector logs | smaller, queryable logs |
| Retention (New Relic) | Metrics 13 mo (aggregated), Spans 8 d, Logs 30 d (PCI: 1 y in sub-account) | sized to need |
| Showback | `bytecountestimate()` by `tenant.id` on the Cost dashboard | teams see their own ingest |
| Guardrail | per-tenant ingest alert (> 2× 7-day average) *(planned)* | stops runaway log loops |

New Relic is billed per GB ingested plus per user. Section 4 of the [cost estimate](../../1_platform_design/multi-tenant-platform/COST_ESTIMATE.md) has the assumptions.

## 9. Validation

```bash
make otel-validate   # otelcol-contrib validate on agent/cluster/gateway configs
make kubeconform     # collector manifests (+ kustomize build in CI)
make validate        # includes alerts/terraform (newrelic provider)
python3 dashboards/generate.py   # regenerate dashboard JSON
```
