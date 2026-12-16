variable "name" {
  description = "Bucket name prefix (globally unique-ish), e.g. examplecorp-platform-prod."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9-]{2,40}$", var.name))
    error_message = "Must be a valid S3 name prefix (lowercase, <= 41 chars)."
  }
}

variable "kms_key_arn" {
  description = "Platform KMS key for SSE-KMS on artifacts/velero buckets (tenant-data objects use per-tenant keys)."
  type        = string
}

variable "tenant_kms_keys" {
  description = "Map tenant -> KMS key ARN. Bucket policy forces objects under tenants/<name>/ to use that tenant's key."
  type        = map(string)
  default     = {}
}

variable "enable_replication" {
  description = "Cross-region replication of artifacts, tenant-data and velero buckets to the DR region."
  type        = bool
  default     = true
}

variable "noncurrent_version_expiry_days" {
  description = "Delete noncurrent object versions after N days."
  type        = number
  default     = 90
}

variable "artifact_expiry_days" {
  description = "Expire CI artifacts after N days (released artifacts are promoted to ECR/GitOps)."
  type        = number
  default     = 180
}

variable "log_retention_days" {
  description = "Retention for S3 server access logs."
  type        = number
  default     = 365
}

variable "tags" {
  description = "Tags applied to all resources."
  type        = map(string)
  default     = {}
}
