############################################
# SLIs / SLOs (New Relic Service Levels). All SLIs are defined with BAD events so the
# burn-rate query shape is identical everywhere: bad/valid / (1 - target).
############################################

# Per-tenant API availability: 99.9% over 28 days.
resource "newrelic_service_level" "tenant_availability" {
  for_each = local.tenants

  guid        = newrelic_workload.tenant[each.key].guid
  name        = "${each.key} API availability"
  description = "Server spans without error / 5xx, tenant ${each.key}"

  events {
    account_id = local.tenant_account[each.key]
    valid_events {
      from  = "Span"
      where = "span.kind = 'server' AND tenant.id = '${each.key}'"
    }
    bad_events {
      from  = "Span"
      where = "span.kind = 'server' AND tenant.id = '${each.key}' AND (otel.status_code = 'ERROR' OR http.response.status_code >= 500)"
    }
  }

  objective {
    target = var.slo_targets.api_availability
    time_window {
      rolling {
        count = 28
        unit  = "DAY"
      }
    }
  }
}

# Platform: deployment success rate 99% (ArgoCD syncs reaching Healthy).
resource "newrelic_service_level" "deployment_success" {
  guid        = newrelic_workload.platform.guid
  name        = "Deployment success rate"
  description = "ArgoCD deployments that complete successfully, all tenants"

  events {
    account_id = var.account_id
    valid_events {
      from  = "Log"
      where = "event.name = 'argocd.deployment'"
    }
    bad_events {
      from  = "Log"
      where = "event.name = 'argocd.deployment' AND deployment.status = 'failure'"
    }
  }

  objective {
    target = var.slo_targets.deployment_success
    time_window {
      rolling {
        count = 28
        unit  = "DAY"
      }
    }
  }
}

# Platform: CI pipeline p95 duration < 15 min, expressed as "95% of runs finish < 900s".
resource "newrelic_service_level" "pipeline_duration" {
  guid        = newrelic_workload.platform.guid
  name        = "CI pipeline duration"
  description = "Share of CI runs finishing within ${var.slo_targets.pipeline_max_seconds}s"

  events {
    account_id = var.account_id
    valid_events {
      from  = "Log"
      where = "event.name = 'cicd.pipeline.run'"
    }
    bad_events {
      from  = "Log"
      where = "event.name = 'cicd.pipeline.run' AND cicd.pipeline.run.duration >= ${var.slo_targets.pipeline_max_seconds}"
    }
  }

  objective {
    target = var.slo_targets.pipeline_duration
    time_window {
      rolling {
        count = 7
        unit  = "DAY"
      }
    }
  }
}

############################################
# Multi-window burn-rate alerts (Google SRE workbook):
#   fast: 14.4x over 1h  -> ~2% of a 30d budget burnt in 1h  -> page (critical)
#   slow:  6x  over 6h   -> ~5% of budget in 6h              -> ticket (warning)
############################################
locals {
  slis = merge(
    { for k, s in newrelic_service_level.tenant_availability : "tenant-${k}-availability" => {
      sli_guid = s.sli_guid, target = var.slo_targets.api_availability,
      account  = local.tenant_account[k], policy = newrelic_alert_policy.tenant[k].id
    } },
    {
      "platform-deployment-success" = {
        sli_guid = newrelic_service_level.deployment_success.sli_guid, target = var.slo_targets.deployment_success,
        account  = var.account_id, policy = newrelic_alert_policy.platform.id
      }
      "platform-pipeline-duration" = {
        sli_guid = newrelic_service_level.pipeline_duration.sli_guid, target = var.slo_targets.pipeline_duration,
        account  = var.account_id, policy = newrelic_alert_policy.platform.id
      }
    },
  )

  burn_windows = {
    fast = { window = 3600, slide = 300, threshold = 14.4, priority = "critical" }
    slow = { window = 21600, slide = 900, threshold = 6, priority = "warning" }
  }

  burn_conditions = merge([
    for sli_key, sli in local.slis : {
      for w_key, w in local.burn_windows : "${sli_key}-${w_key}" => merge(sli, w, { sli_key = sli_key, speed = w_key })
    }
  ]...)
}

resource "newrelic_nrql_alert_condition" "burn_rate" {
  for_each = local.burn_conditions

  account_id                   = each.value.account
  policy_id                    = each.value.policy
  type                         = "static"
  name                         = "SLO burn rate (${each.value.speed}) - ${each.value.sli_key}"
  description                  = "Error budget burning ${each.value.threshold}x faster than sustainable. Runbook: SLI_SLO.md#burn-rate-response"
  enabled                      = true
  aggregation_method           = "event_timer"
  aggregation_timer            = 60
  aggregation_window           = each.value.window
  slide_by                     = each.value.slide
  violation_time_limit_seconds = 86400

  nrql {
    query = "FROM Metric SELECT (sum(newrelic.sli.bad) / sum(newrelic.sli.valid) * 100) / (100 - ${each.value.target}) AS 'burn_rate' WHERE sli.guid = '${each.value.sli_guid}'"
  }

  dynamic "critical" {
    for_each = each.value.priority == "critical" ? [1] : []
    content {
      operator              = "above"
      threshold             = each.value.threshold
      threshold_duration    = each.value.window
      threshold_occurrences = "at_least_once"
    }
  }

  dynamic "warning" {
    for_each = each.value.priority == "warning" ? [1] : []
    content {
      operator              = "above"
      threshold             = each.value.threshold
      threshold_duration    = each.value.window
      threshold_occurrences = "at_least_once"
    }
  }
}
