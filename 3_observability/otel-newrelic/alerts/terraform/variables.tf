variable "account_id" {
  description = "Shared New Relic account (EU data center) receiving non-regulated tenant + platform telemetry."
  type        = number
}

variable "pci_account_id" {
  description = "Dedicated New Relic sub-account for PCI tenants (separate access, retention, data partition)."
  type        = number
}

variable "tenants_dir" {
  description = "Tenant onboarding YAML directory (same files as Terraform/ArgoCD)."
  type        = string
  default     = "../../../../2_infrastructure/tenants"
}

variable "platform_webhook_url" {
  description = "Platform on-call webhook (PagerDuty Events v2 / Opsgenie / Slack)."
  type        = string
  sensitive   = true
}

variable "tenant_webhook_urls" {
  description = "Map tenant -> team webhook. Tenants without an entry route to the platform webhook."
  type        = map(string)
  default     = {}
  sensitive   = true
}

variable "slo_targets" {
  description = "SLO targets (%) - see SLI_SLO.md."
  type = object({
    api_availability     = number
    deployment_success   = number
    pipeline_duration    = number
    pipeline_max_seconds = number
  })
  default = {
    api_availability     = 99.9
    deployment_success   = 99.0
    pipeline_duration    = 95.0 # 95% of pipeline runs finish under pipeline_max_seconds (== p95 < 15 min)
    pipeline_max_seconds = 900
  }
}
