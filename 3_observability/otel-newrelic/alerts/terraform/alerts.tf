############################################
# Alert policies: one platform policy + one per tenant (routing = isolation of noise:
# a team is only paged for its own namespace; platform owns shared capacity/pipeline).
############################################
resource "newrelic_alert_policy" "platform" {
  name                = "platform"
  incident_preference = "PER_CONDITION_AND_TARGET"
}

resource "newrelic_alert_policy" "tenant" {
  for_each = local.tenants

  account_id          = local.tenant_account[each.key]
  name                = "tenant-${each.key}"
  incident_preference = "PER_CONDITION_AND_TARGET"
}

############################################
# Platform conditions
############################################
locals {
  platform_conditions = {
    telemetry-export-failures = {
      description = "OTel gateway failing to export to New Relic (data loss risk; persistent queue buffering)."
      query       = "FROM Metric SELECT rate(sum(otelcol_exporter_send_failed_spans), 1 minute) + rate(sum(otelcol_exporter_send_failed_metric_points), 1 minute) + rate(sum(otelcol_exporter_send_failed_log_records), 1 minute)"
      critical    = 100
      warning     = 0
      duration    = 600
    }
    unattributed-telemetry = {
      description = "Telemetry without tenant.id reached New Relic -> tenant isolation/showback gap. Check namespace labels."
      query       = "FROM Metric, Span, Log SELECT count(*) WHERE tenant.id = 'unattributed'"
      critical    = 1000
      warning     = 0
      duration    = 900
    }
    nodes-not-ready = {
      description = "Nodes NotReady."
      query       = "FROM Metric SELECT uniqueCount(k8s.node.name) WHERE metricName = 'k8s.node.condition_ready' AND k8s.node.condition_ready = 0"
      critical    = 2
      warning     = 0
      duration    = 600
    }
    karpenter-provisioning-errors = {
      description = "Karpenter cannot launch capacity (ICE, quota, IAM). Pending pods will follow."
      query       = "FROM Metric SELECT rate(sum(karpenter_cloudprovider_errors_total), 5 minutes)"
      critical    = 5
      warning     = 0
      duration    = 900
    }
    pods-pending-cluster = {
      description = "Pods pending > 15 min cluster-wide: capacity or scheduling problem (platform-owned)."
      query       = "FROM Metric SELECT sum(kube_pod_status_phase) WHERE phase = 'Pending'"
      critical    = 25
      warning     = 5
      duration    = 900
    }
    argocd-sync-failures = {
      description = "ArgoCD sync failures across tenants (GitOps control plane health)."
      query       = "FROM Metric SELECT rate(sum(argocd_app_sync_total), 15 minutes) WHERE phase IN ('Error', 'Failed')"
      critical    = 10
      warning     = 3
      duration    = 900
    }
  }
}

resource "newrelic_nrql_alert_condition" "platform" {
  for_each = local.platform_conditions

  policy_id                    = newrelic_alert_policy.platform.id
  type                         = "static"
  name                         = "platform - ${each.key}"
  description                  = each.value.description
  aggregation_method           = "event_flow"
  aggregation_delay            = 120
  aggregation_window           = 60
  violation_time_limit_seconds = 86400

  nrql {
    query = each.value.query
  }

  critical {
    operator              = "above"
    threshold             = each.value.critical
    threshold_duration    = each.value.duration
    threshold_occurrences = "all"
  }

  warning {
    operator              = "above"
    threshold             = each.value.warning
    threshold_duration    = each.value.duration
    threshold_occurrences = "all"
  }
}

# Loss of signal: the gateway itself stopped reporting -> we are blind.
resource "newrelic_nrql_alert_condition" "telemetry_heartbeat" {
  policy_id                      = newrelic_alert_policy.platform.id
  type                           = "static"
  name                           = "platform - otel gateway heartbeat lost"
  aggregation_method             = "event_flow"
  aggregation_delay              = 120
  aggregation_window             = 60
  expiration_duration            = 600
  open_violation_on_expiration   = true
  close_violations_on_expiration = false

  nrql {
    query = "FROM Metric SELECT count(otelcol_process_uptime)"
  }

  critical {
    operator              = "below"
    threshold             = 1
    threshold_duration    = 600
    threshold_occurrences = "all"
  }
}

############################################
# Per-tenant conditions (FACETed, filtered by tenant.id)
############################################
locals {
  tenant_condition_templates = {
    quota-near-limit = {
      description = "ResourceQuota above 90% - deployments will start failing admission. Request a quota bump via tenant YAML PR."
      query       = "FROM Metric SELECT latest(k8s.resource_quota.used) / latest(k8s.resource_quota.hard_limit) * 100 WHERE tenant.id = '%s' FACET resource"
      critical    = 95
      warning     = 85
      duration    = 900
    }
    crashlooping-pods = {
      description = "Container restarting repeatedly (CrashLoopBackOff / OOMKilled)."
      query       = "FROM Metric SELECT max(k8s.container.restarts) - min(k8s.container.restarts) WHERE tenant.id = '%s' FACET k8s.pod.name"
      critical    = 5
      warning     = 2
      duration    = 900
    }
    error-rate = {
      description = "Server error rate above threshold (complements SLO burn alerts for fast detection)."
      query       = "FROM Span SELECT percentage(count(*), WHERE otel.status_code = 'ERROR' OR http.response.status_code >= 500) WHERE span.kind = 'server' AND tenant.id = '%s' FACET service.name"
      critical    = 10
      warning     = 5
      duration    = 300
    }
    memory-near-limit = {
      description = "Pods using >90% of memory limit (OOM risk)."
      query       = "FROM Metric SELECT max(k8s.pod.memory_limit_utilization) * 100 WHERE tenant.id = '%s' FACET k8s.pod.name"
      critical    = 95
      warning     = 90
      duration    = 600
    }
  }

  tenant_conditions = merge([
    for t in keys(local.tenants) : {
      for c_key, c in local.tenant_condition_templates : "${t}-${c_key}" => merge(c, { tenant = t, name = c_key })
    }
  ]...)
}

resource "newrelic_nrql_alert_condition" "tenant" {
  for_each = local.tenant_conditions

  account_id                   = local.tenant_account[each.value.tenant]
  policy_id                    = newrelic_alert_policy.tenant[each.value.tenant].id
  type                         = "static"
  name                         = "${each.value.tenant} - ${each.value.name}"
  description                  = each.value.description
  aggregation_method           = "event_flow"
  aggregation_delay            = 120
  aggregation_window           = 60
  violation_time_limit_seconds = 86400

  nrql {
    query = format(each.value.query, each.value.tenant)
  }

  critical {
    operator              = "above"
    threshold             = each.value.critical
    threshold_duration    = each.value.duration
    threshold_occurrences = "all"
  }

  warning {
    operator              = "above"
    threshold             = each.value.warning
    threshold_duration    = each.value.duration
    threshold_occurrences = "all"
  }
}
