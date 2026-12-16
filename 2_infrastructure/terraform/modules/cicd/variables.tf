variable "name" {
  description = "Platform/environment prefix, e.g. platform-prod."
  type        = string
}

variable "tenants" {
  description = "Map tenant name -> CI settings (from tenants/*.yaml)."
  type = map(object({
    costCenter          = string
    ecrRepositories     = list(string)
    githubRepositories  = list(string)
    deployBranchPattern = optional(string, "refs/heads/main")
  }))

  validation {
    condition = alltrue(flatten([
      for t in values(var.tenants) : [for r in t.githubRepositories : can(regex("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", r))]
    ]))
    error_message = "githubRepositories entries must be 'org/repo'."
  }
}

variable "create_github_oidc_provider" {
  description = "Create the token.actions.githubusercontent.com OIDC provider (only one per account)."
  type        = bool
  default     = true
}

variable "artifact_bucket_arn" {
  description = "S3 artifact bucket; each tenant's CI role may write only tenants/<name>/*."
  type        = string
}

variable "ecr_kms_key_arn" {
  description = "KMS key for ECR repository encryption."
  type        = string
}

variable "permissions_boundary_arn" {
  description = "Permissions boundary applied to CI roles."
  type        = string
}

variable "image_retention_count" {
  description = "Number of tagged release images kept per repository."
  type        = number
  default     = 50

  validation {
    condition     = var.image_retention_count >= 10
    error_message = "Keep at least 10 images to allow rollbacks."
  }
}

variable "untagged_expiry_days" {
  description = "Days after which untagged (intermediate) images are expired."
  type        = number
  default     = 7
}

variable "tags" {
  description = "Tags applied to all resources."
  type        = map(string)
  default     = {}
}
