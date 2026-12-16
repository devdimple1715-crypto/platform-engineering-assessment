#!/usr/bin/env python3
"""Generate importable New Relic dashboard JSON (NerdGraph / UI "Import dashboard").

Dashboards are defined compactly here so queries stay consistent (same tenant filter,
same metric names) and re-rendered with `python3 generate.py`. The placeholder account
id 1234567 is replaced at deploy time (Terraform newrelic_one_dashboard_json does
replace(file(...), "1234567", var.account_id)).

Metric-name note: Prometheus-scraped counters arrive with `_total` removed (Prometheus
receiver name normalisation, default on in collector 0.120). Verify in Data explorer.
"""
import json
import pathlib

ACCOUNT = 1234567
OUT = pathlib.Path(__file__).parent
TENANT_FILTER = "tenant.id = {{tenant}}"
EXCLUDE_PLATFORM = "tenant.id NOT IN ('platform', 'unattributed')"

TENANT_VARIABLE = {
    "name": "tenant",
    "title": "Tenant",
    "type": "NRQL",
    "nrqlQuery": {
        "accountIds": [ACCOUNT],
        "query": f"FROM Metric SELECT uniques(tenant.id) WHERE {EXCLUDE_PLATFORM} SINCE 1 day ago",
    },
    "defaultValues": [{"value": {"string": "payments"}}],
    "isMultiSelection": False,
    "replacementStrategy": "STRING",
    "items": None,
    "options": {"ignoreTimeRange": True},
}


def w(title, query, viz="line", col=1, row=1, width=4, height=3, extra_queries=()):
    viz_ids = {
        "line": "viz.line", "area": "viz.area", "bar": "viz.bar", "billboard": "viz.billboard",
        "table": "viz.table", "pie": "viz.pie", "stacked": "viz.stacked-bar",
    }
    queries = [query, *extra_queries]
    return {
        "title": title,
        "layout": {"column": col, "row": row, "width": width, "height": height},
        "linkedEntityGuids": None,
        "visualization": {"id": viz_ids[viz]},
        "rawConfiguration": {
            "nrqlQueries": [{"accountIds": [ACCOUNT], "query": q} for q in queries],
            "platformOptions": {"ignoreTimeRange": False},
        },
    }


def grid(widgets):
    """Lay widgets out left-to-right, 12 columns wide."""
    out, col, row = [], 1, 1
    for wd in widgets:
        width = wd["layout"]["width"]
        if col + width - 1 > 12:
            col, row = 1, row + 3
        wd["layout"].update({"column": col, "row": row})
        out.append(wd)
        col += width
    return out


def dashboard(name, description, pages, variables=None):
    return {
        "name": name,
        "description": description,
        "permissions": "PUBLIC_READ_ONLY",
        "pages": [{"name": p, "description": None, "widgets": grid(ws)} for p, ws in pages],
        "variables": variables or [],
    }


SERVER_SPANS = "FROM Span WHERE span.kind = 'server'"
BAD_SPAN = "(otel.status_code = 'ERROR' OR http.response.status_code >= 500)"

platform_overview = dashboard(
    "Platform - Overview",
    "Golden signals across all tenants, cluster capacity and telemetry-pipeline health.",
    [
        ("Golden signals", [
            w("Active tenants", f"FROM Metric SELECT uniqueCount(tenant.id) AS 'tenants' WHERE {EXCLUDE_PLATFORM} SINCE 1 hour ago", "billboard", width=3),
            w("Platform availability (30d, SLO 99.9%)", f"{SERVER_SPANS} SELECT percentage(count(*), WHERE NOT {BAD_SPAN}) AS 'availability %' SINCE 30 days ago", "billboard", width=3),
            w("Requests / min", f"{SERVER_SPANS} SELECT rate(count(*), 1 minute) SINCE 1 hour ago", "billboard", width=3),
            w("Unattributed telemetry (must be 0)", "FROM Metric, Span, Log SELECT count(*) WHERE tenant.id = 'unattributed' SINCE 1 hour ago", "billboard", width=3),
            w("Traffic by tenant", f"{SERVER_SPANS} SELECT rate(count(*), 1 minute) FACET tenant.id TIMESERIES", "area", width=6),
            w("Error rate % by tenant", f"{SERVER_SPANS} SELECT percentage(count(*), WHERE {BAD_SPAN}) FACET tenant.id TIMESERIES", width=6),
            w("p95 latency (ms) by tenant", f"{SERVER_SPANS} SELECT percentile(duration.ms, 95) FACET tenant.id TIMESERIES", width=6),
            w("Saturation: pending pods by tenant", "FROM Metric SELECT sum(kube_pod_status_phase) WHERE phase = 'Pending' FACET tenant.id TIMESERIES", width=6),
        ]),
        ("Cluster capacity", [
            w("Cluster CPU usage vs allocatable %", "FROM Metric SELECT sum(k8s.node.cpu.usage) / sum(k8s.node.allocatable_cpu) * 100 AS 'CPU %' TIMESERIES", width=6),
            w("Nodes by pool / capacity type", "FROM Metric SELECT uniqueCount(node_name) WHERE metricName = 'karpenter_nodes_allocatable' FACET nodepool, capacity_type TIMESERIES", "stacked", width=6),
            w("Not-ready nodes", "FROM Metric SELECT uniqueCount(k8s.node.name) WHERE metricName = 'k8s.node.condition_ready' AND k8s.node.condition_ready = 0 TIMESERIES", width=4),
            w("Karpenter provisioning errors", "FROM Metric SELECT rate(sum(karpenter_cloudprovider_errors_total), 5 minutes) FACET error TIMESERIES", width=4),
            w("Kyverno admission denials", "FROM Metric SELECT rate(sum(kyverno_policy_results), 5 minutes) WHERE rule_result = 'fail' FACET policy_name TIMESERIES", width=4),
        ]),
        ("Telemetry pipeline", [
            w("Gateway export success vs failure (spans)", "FROM Metric SELECT rate(sum(otelcol_exporter_sent_spans), 1 minute) AS 'sent', rate(sum(otelcol_exporter_send_failed_spans), 1 minute) AS 'failed' TIMESERIES", width=6),
            w("Gateway queue size", "FROM Metric SELECT max(otelcol_exporter_queue_size) FACET exporter TIMESERIES", width=6),
            w("Ingest GB by tenant (today)", "FROM Span, Log, Metric SELECT bytecountestimate() / 1e9 AS 'GB' FACET tenant.id SINCE today", "bar", width=12),
        ]),
    ],
)

tenant_view = dashboard(
    "Platform - Tenant view",
    "Everything one team needs about its namespace. Every query is filtered by tenant.id via the {{tenant}} variable.",
    [
        ("Service health", [
            w("Requests / min", f"{SERVER_SPANS} AND {TENANT_FILTER} SELECT rate(count(*), 1 minute)", "billboard", width=3),
            w("Error rate %", f"{SERVER_SPANS} AND {TENANT_FILTER} SELECT percentage(count(*), WHERE {BAD_SPAN})", "billboard", width=3),
            w("p95 latency (ms)", f"{SERVER_SPANS} AND {TENANT_FILTER} SELECT percentile(duration.ms, 95)", "billboard", width=3),
            w("Availability 30d (SLO 99.9%)", f"{SERVER_SPANS} AND {TENANT_FILTER} SELECT percentage(count(*), WHERE NOT {BAD_SPAN}) SINCE 30 days ago", "billboard", width=3),
            w("Throughput by service", f"{SERVER_SPANS} AND {TENANT_FILTER} SELECT rate(count(*), 1 minute) FACET service.name TIMESERIES", width=6),
            w("p95 latency by service", f"{SERVER_SPANS} AND {TENANT_FILTER} SELECT percentile(duration.ms, 95) FACET service.name TIMESERIES", width=6),
            w("Error logs", f"FROM Log SELECT count(*) WHERE {TENANT_FILTER} AND severity.text IN ('ERROR', 'FATAL') FACET service.name TIMESERIES", width=6),
            w("Top error messages", f"FROM Log SELECT count(*) WHERE {TENANT_FILTER} AND severity.text IN ('ERROR', 'FATAL') FACET message LIMIT 10", "table", width=6),
        ]),
        ("Resources & quota", [
            w("CPU: used vs requested vs limit (cores)",
              f"FROM Metric SELECT sum(k8s.pod.cpu.usage) AS 'used' WHERE {TENANT_FILTER} TIMESERIES", width=6,
              extra_queries=(f"FROM Metric SELECT sum(kube_pod_container_resource_requests) AS 'requested' WHERE {TENANT_FILTER} AND resource = 'cpu' TIMESERIES",
                             f"FROM Metric SELECT sum(kube_pod_container_resource_limits) AS 'limit' WHERE {TENANT_FILTER} AND resource = 'cpu' TIMESERIES")),
            w("Memory: working set vs requested (GiB)",
              f"FROM Metric SELECT sum(k8s.pod.memory.working_set) / 1073741824 AS 'working set' WHERE {TENANT_FILTER} TIMESERIES", width=6,
              extra_queries=(f"FROM Metric SELECT sum(kube_pod_container_resource_requests) / 1073741824 AS 'requested' WHERE {TENANT_FILTER} AND resource = 'memory' TIMESERIES",)),
            w("Quota usage %", f"FROM Metric SELECT latest(k8s.resource_quota.used) / latest(k8s.resource_quota.hard_limit) * 100 AS 'used %' WHERE {TENANT_FILTER} FACET resource", "bar", width=4),
            w("Request utilisation (CPU / memory)", f"FROM Metric SELECT average(k8s.pod.cpu_request_utilization) * 100 AS 'cpu %', average(k8s.pod.memory_request_utilization) * 100 AS 'mem %' WHERE {TENANT_FILTER} TIMESERIES", width=4),
            w("Container restarts (top pods)", f"FROM Metric SELECT max(k8s.container.restarts) WHERE {TENANT_FILTER} FACET k8s.pod.name LIMIT 10", "table", width=4),
            w("OOMKilled / restarts trend", f"FROM Metric SELECT rate(sum(kube_pod_container_status_restarts), 10 minutes) WHERE {TENANT_FILTER} FACET container TIMESERIES", width=6),
            w("Policy violations (Kyverno)", f"FROM Metric SELECT sum(kyverno_policy_results) WHERE {TENANT_FILTER} AND rule_result = 'fail' FACET policy_name", "bar", width=6),
        ]),
        ("Delivery", [
            w("Recent deployments", f"FROM Log SELECT timestamp, app, revision, deployment.status WHERE event.name = 'argocd.deployment' AND {TENANT_FILTER} LIMIT 20", "table", width=8),
            w("Pipeline success % (7d)", f"FROM Log SELECT percentage(count(*), WHERE cicd.pipeline.result = 'success') WHERE event.name = 'cicd.pipeline.run' AND {TENANT_FILTER} SINCE 7 days ago", "billboard", width=4),
        ]),
    ],
    variables=[TENANT_VARIABLE],
)

PIPE = "FROM Log WHERE event.name = 'cicd.pipeline.run'"
DEPLOY = "FROM Log WHERE event.name = 'argocd.deployment'"
cicd_dora = dashboard(
    "Platform - CI/CD & DORA",
    "Pipeline performance (GitHub Actions -> OTLP) and DORA metrics (ArgoCD webhooks -> OTel gateway).",
    [
        ("DORA", [
            w("Deployment frequency (per day, 30d)", f"{DEPLOY} AND deployment.status = 'success' SELECT count(*) / 30 AS 'deploys/day' FACET tenant.id SINCE 30 days ago", "bar", width=6),
            w("Change failure rate % (30d)", f"{DEPLOY} SELECT percentage(count(*), WHERE deployment.status = 'failure') FACET tenant.id SINCE 30 days ago", "bar", width=6),
            w("Lead time for changes (hours, p50/p90)", f"{PIPE} AND cicd.change.lead_time IS NOT NULL SELECT percentile(cicd.change.lead_time, 50, 90) / 3600 FACET tenant.id SINCE 30 days ago", "table", width=6),
            w("MTTR (minutes, from NR incidents)", "FROM NrAiIncident SELECT average(durationSeconds) / 60 AS 'MTTR min' WHERE event = 'close' FACET policyName SINCE 30 days ago", "table", width=6),
            w("Deployments over time", f"{DEPLOY} SELECT count(*) FACET deployment.status TIMESERIES 1 day SINCE 30 days ago", "stacked", width=12),
        ]),
        ("Pipeline performance", [
            w("Pipeline success rate % by tenant", f"{PIPE} SELECT percentage(count(*), WHERE cicd.pipeline.result = 'success') FACET tenant.id SINCE 7 days ago", "bar", width=6),
            w("Build duration p50/p95 (min) - SLO p95 < 15 min", f"{PIPE} SELECT percentile(cicd.pipeline.run.duration, 50, 95) / 60 FACET tenant.id TIMESERIES", width=6),
            w("Queue time p95 (s)", f"{PIPE} SELECT percentile(cicd.pipeline.run.queue_time, 95) FACET tenant.id TIMESERIES", width=6),
            w("Runs by result", f"FROM Metric SELECT sum(cicd.pipeline.runs) FACET cicd.pipeline.result TIMESERIES", "stacked", width=6),
            w("Slowest pipelines (7d)", f"{PIPE} SELECT max(cicd.pipeline.run.duration) / 60 AS 'max min', count(*) AS runs FACET tenant.id, cicd.pipeline.name SINCE 7 days ago LIMIT 15", "table", width=12),
            w("ArgoCD sync failures", "FROM Metric SELECT sum(argocd_app_sync_total) WHERE phase != 'Succeeded' FACET tenant.id TIMESERIES", width=12),
        ]),
    ],
)

# Showback uses a blended rate as an explicit ASSUMPTION (see COST_ESTIMATE.md):
# ~0.045 USD per requested vCPU-hour, ~0.006 USD per requested GiB-hour (eu-central-1, spot/OD mix).
CPU_RATE, MEM_RATE = 0.045, 0.006
cost_util = dashboard(
    "Platform - Cost & Utilisation",
    f"Per-tenant showback on REQUESTED resources (blended estimate {CPU_RATE} USD/vCPU-h, {MEM_RATE} USD/GiB-h) and efficiency.",
    [
        ("Showback", [
            w("Requested vCPU by tenant",
              "FROM (FROM Metric SELECT latest(kube_pod_container_resource_requests) AS v WHERE resource = 'cpu' FACET tenant.id, pod, container LIMIT MAX) SELECT sum(v) FACET tenant.id",
              "bar", width=6),
            w("Est. monthly compute USD by tenant",
              f"FROM (FROM Metric SELECT latest(kube_pod_container_resource_requests) AS v WHERE resource = 'cpu' FACET tenant.id, pod, container LIMIT MAX) SELECT sum(v) * {CPU_RATE} * 730 AS 'USD/month (est.)' FACET tenant.id",
              "table", width=6),
            w("Requested vs used CPU, all tenants (gap = idle reservation)",
              f"FROM Metric SELECT sum(kube_pod_container_resource_requests) AS 'requested' WHERE resource = 'cpu' AND {EXCLUDE_PLATFORM} TIMESERIES",
              width=6,
              extra_queries=(f"FROM Metric SELECT sum(k8s.pod.cpu.usage) AS 'used' WHERE {EXCLUDE_PLATFORM} TIMESERIES",)),
            w("Request efficiency % (usage / requests)", "FROM Metric SELECT average(k8s.pod.cpu_request_utilization) * 100 AS 'cpu', average(k8s.pod.memory_request_utilization) * 100 AS 'mem' FACET tenant.id", "table", width=6),
        ]),
        ("Infrastructure", [
            w("Spot vs on-demand nodes", "FROM Metric SELECT uniqueCount(node_name) WHERE metricName = 'karpenter_nodes_allocatable' FACET capacity_type TIMESERIES", "area", width=6),
            w("Node CPU utilisation % (by pool)", "FROM Metric SELECT average(k8s.node.cpu.usage) / average(k8s.node.allocatable_cpu) * 100 FACET k8s.node.name LIMIT 20 TIMESERIES", width=6),
            w("Karpenter consolidation (nodes disrupted)", "FROM Metric SELECT sum(karpenter_voluntary_disruption_decisions) FACET decision, reason TIMESERIES", "stacked", width=6),
            w("NodePool usage vs limit (CPU)", "FROM Metric SELECT latest(karpenter_nodepools_usage) AS 'usage', latest(karpenter_nodepools_limit) AS 'limit' WHERE resource_type = 'cpu' FACET nodepool", "table", width=6),
            w("Observability ingest GB by tenant (30d)", "FROM Span, Log, Metric SELECT bytecountestimate() / 1e9 AS 'GB' FACET tenant.id SINCE 30 days ago", "bar", width=12),
        ]),
    ],
)

for fname, d in {
    "platform-overview.json": platform_overview,
    "tenant-view.json": tenant_view,
    "cicd-dora.json": cicd_dora,
    "cost-utilization.json": cost_util,
}.items():
    (OUT / fname).write_text(json.dumps(d, indent=2) + "\n")
    print(f"wrote {fname}: {sum(len(p['widgets']) for p in d['pages'])} widgets")
