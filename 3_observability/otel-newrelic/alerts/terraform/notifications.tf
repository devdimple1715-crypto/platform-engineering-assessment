############################################
# Alert routing: platform policy -> platform on-call; tenant-<x> policy -> team <x>.
############################################
resource "newrelic_notification_destination" "platform" {
  name = "platform-oncall"
  type = "WEBHOOK"

  property {
    key   = "url"
    value = var.platform_webhook_url
  }
}

resource "newrelic_notification_destination" "tenant" {
  for_each = local.tenants

  account_id = local.tenant_account[each.key]
  name       = "tenant-${each.key}"
  type       = "WEBHOOK"

  property {
    key   = "url"
    value = lookup(var.tenant_webhook_urls, each.key, var.platform_webhook_url)
  }
}

locals {
  payload = <<-EOT
    {
      "title": {{ json annotations.title.[0] }},
      "priority": {{ json priority }},
      "state": {{ json state }},
      "policy": {{ json accumulations.policyName.[0] }},
      "condition": {{ json accumulations.conditionName.[0] }},
      "tenant": {{ json accumulations.tag.tenant.id.[0] }},
      "issueUrl": {{ json issuePageUrl }}
    }
  EOT
}

resource "newrelic_notification_channel" "platform" {
  name           = "platform-oncall"
  type           = "WEBHOOK"
  destination_id = newrelic_notification_destination.platform.id
  product        = "IINT"

  property {
    key   = "payload"
    value = local.payload
    label = "Payload Template"
  }
}

resource "newrelic_notification_channel" "tenant" {
  for_each = local.tenants

  account_id     = local.tenant_account[each.key]
  name           = "tenant-${each.key}"
  type           = "WEBHOOK"
  destination_id = newrelic_notification_destination.tenant[each.key].id
  product        = "IINT"

  property {
    key   = "payload"
    value = local.payload
    label = "Payload Template"
  }
}

resource "newrelic_workflow" "platform" {
  name                  = "platform-oncall"
  muting_rules_handling = "NOTIFY_ALL_ISSUES"

  issues_filter {
    name = "platform-policy"
    type = "FILTER"

    predicate {
      attribute = "labels.policyIds"
      operator  = "EXACTLY_MATCHES"
      values    = [newrelic_alert_policy.platform.id]
    }
  }

  destination {
    channel_id = newrelic_notification_channel.platform.id
  }
}

resource "newrelic_workflow" "tenant" {
  for_each = local.tenants

  account_id            = local.tenant_account[each.key]
  name                  = "tenant-${each.key}"
  muting_rules_handling = "NOTIFY_ALL_ISSUES"

  issues_filter {
    name = "tenant-policy"
    type = "FILTER"

    predicate {
      attribute = "labels.policyIds"
      operator  = "EXACTLY_MATCHES"
      values    = [newrelic_alert_policy.tenant[each.key].id]
    }
  }

  destination {
    channel_id = newrelic_notification_channel.tenant[each.key].id
  }
}
