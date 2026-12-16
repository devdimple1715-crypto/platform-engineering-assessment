# SLIs, SLOs and Error Budgets

All SLOs are implemented as code in [`alerts/terraform/slo.tf`](alerts/terraform/slo.tf) (New Relic Service Levels).
Burn-rate alerts are in the same file. Every SLI is tenant-scoped where it makes sense, so a team's budget is never consumed by another team's errors.

## SLO catalogue

| # | SLO | SLI (good / valid) | Target | Window | Source signal | Owner |
|---|-----|--------------------|--------|--------|---------------|-------|
| 1 | **Tenant API availability** | server spans without `ERROR` status or HTTP 5xx / all server spans, per `tenant.id` | **99.9 %** | 28 d rolling | OTLP traces (`Span`) | Tenant team |
| 2 | **Deployment success rate** | ArgoCD deployments reaching `Succeeded` + `Healthy` / all deployments | **99 %** | 28 d rolling | ArgoCD notifications → OTel gateway (`Log`, `event.name = argocd.deployment`) | Platform |
| 3 | **CI pipeline duration** | runs finishing in < 15 min / all runs (≙ **p95 < 15 min**) | **95 %** | 7 d rolling | GitHub Actions emitter (`Log`, `event.name = cicd.pipeline.run`) | Platform |
| 4 | Platform API (EKS) availability | `apiserver_request_total` non-5xx / all | 99.95 % | 28 d | EKS control-plane metrics *(dashboards only; AWS SLA-backed)* | Platform |
| 5 | Telemetry completeness | data points with a real `tenant.id` / all | 99.99 % | 7 d | gateway `transform/tenant_guarantee` | Platform |

**Why these targets.** 99.9 % gives about 40 min of error budget per 28 days. That is realistic for multi-AZ services on a shared cluster, and still strict enough to matter. A deployment success target of 99 % reflects that GitOps syncs can fail for legitimate reasons, such as a bad manifest, and we want to see that trend. Pipeline p95 under 15 min is the developer-experience promise we make to 250 engineers.

*Alternatives considered:* a latency SLO per tenant (e.g. p99 < 500 ms). It is deferred because latency targets are service-specific, so teams add their own SLIs on their workload using the same pattern.

## Error budget policy

| Budget remaining (window) | Action |
|---------------------------|--------|
| > 50 % | Ship freely |
| 25 – 50 % | Changes need a rollback plan in the PR; risky migrations postponed |
| < 25 % | Feature freeze for that tenant's services; only reliability work + fixes |
| exhausted | Post-incident review mandatory; platform may require canary (Argo Rollouts) for that tenant |

## Burn-rate alerting (multi-window, multi-burn-rate)

Query shape (identical for all SLIs, because every SLI is defined with *bad* events):

```sql
FROM Metric
SELECT (sum(newrelic.sli.bad) / sum(newrelic.sli.valid) * 100) / (100 - <target>) AS 'burn_rate'
WHERE sli.guid = '<sli guid>'
```

| Alert | Window | Burn rate | Budget consumed when it fires | Severity | Route |
|-------|--------|-----------|-------------------------------|----------|-------|
| Fast burn | 1 h (slide 5 min) | > 14.4× | ~2 % of a 30-day budget in 1 h | **critical → page** | tenant on-call (tenant SLOs) / platform on-call |
| Slow burn | 6 h (slide 15 min) | > 6× | ~5 % in 6 h | warning → ticket | same channel, non-paging |

*Why:* this follows the multi-window approach in the Google SRE Workbook. Fast burn catches outages within minutes, and slow burn catches the slow leaks a plain threshold alert misses. A single-threshold alert (for example "error rate > 1 %") pages either too often or too late.

### Burn-rate response

1. Open the **Tenant view** dashboard filtered to the tenant; check *Recent deployments* first, since most burns follow a change.
2. If a deployment correlates: roll back in ArgoCD (`argocd app rollback <tenant>-workloads`). The tenant has `sync`/`action` rights on its own project.
3. If there was no deployment, look at quota usage, pending pods and node health on **Platform – Overview**. If the platform is the cause, hand over to platform on-call.
4. Record the incident; MTTR is derived automatically from `NrAiIncident` close events.

## Assumptions

- New Relic NRQL alert `aggregation_window` supports 6 h (21 600 s). If the account limit is lower, reduce the slow-burn window to 2 h and the threshold to 12×.
- Service Level `rolling` windows are limited to 1/7/28 days, so 28 d stands in for "30 d".
