variable "tenant" {
  description = <<-EOT
    Tenant definition, decoded from 2_infrastructure/tenants/<name>.yaml (the single
    self-service onboarding file shared with ArgoCD). Only AWS-relevant fields are used here.
  EOT
  type = object({
    name        = string
    costCenter  = string
    tier        = optional(string, "standard")
    compliance  = optional(string, "none")
    owners      = object({ ssoRoleArn = string, slack = optional(string, ""), email = optional(string, "") })
    database    = optional(object({ enabled = bool }), { enabled = false })
    viewerRoles = optional(list(string), [])
  })

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,30}$", var.tenant.name))
    error_message = "tenant.name must be a DNS-1123 label (lowercase, digits, hyphens, max 31 chars)."
  }

  validation {
    condition     = contains(["standard", "dedicated"], var.tenant.tier)
    error_message = "tenant.tier must be 'standard' (shared nodes) or 'dedicated' (own Karpenter NodePool)."
  }
}

variable "cluster_name" {
  description = "EKS cluster the tenant namespace lives in."
  type        = string
}

variable "cluster_oidc_issuer_url" {
  description = "Cluster OIDC issuer URL (IRSA, used by External Secrets SecretStore JWT auth)."
  type        = string
}

variable "oidc_provider_arn" {
  description = "IAM OIDC provider ARN for the cluster."
  type        = string
}

variable "permissions_boundary_arn" {
  description = "Permissions boundary applied to every tenant IAM role (caps privilege even if a policy is too broad)."
  type        = string
}

variable "tenant_data_bucket_arn" {
  description = "Shared tenant-data S3 bucket; each tenant is confined to the tenants/<name>/ prefix."
  type        = string
}

variable "rds_endpoint" {
  description = "RDS endpoint (host) written into the tenant DB credential secret."
  type        = string
  default     = ""
}

variable "platform_name" {
  description = "Platform/environment prefix, e.g. platform-prod."
  type        = string
}

variable "tags" {
  description = "Base tags; tenant + cost-center tags are added automatically."
  type        = map(string)
  default     = {}
}
