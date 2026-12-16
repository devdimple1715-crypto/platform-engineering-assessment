output "dashboard_permalinks" {
  description = "Dashboard URLs."
  value       = { for k, d in newrelic_one_dashboard_json.this : k => d.permalink }
}

output "tenant_workload_guids" {
  description = "Per-tenant workload GUIDs (grant team access / build per-tenant views)."
  value       = { for k, w in newrelic_workload.tenant : k => w.guid }
}

output "slo_sli_guids" {
  description = "SLI GUIDs used by burn-rate conditions."
  value       = { for k, v in local.slis : k => v.sli_guid }
}
