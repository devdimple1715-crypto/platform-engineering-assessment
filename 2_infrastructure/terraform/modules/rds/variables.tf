variable "name" {
  description = "Identifier prefix, e.g. platform-prod."
  type        = string
}

variable "subnet_ids" {
  description = "Database subnet IDs (no internet route)."
  type        = list(string)

  validation {
    condition     = length(var.subnet_ids) >= 2
    error_message = "RDS Multi-AZ needs subnets in at least two AZs."
  }
}

variable "security_group_ids" {
  description = "Security groups for the instance (5432 from nodes only)."
  type        = list(string)
}

variable "engine_version" {
  description = "PostgreSQL major version."
  type        = string
  default     = "17"
}

variable "instance_class" {
  description = "Instance class. Graviton (r7g/m7g) recommended."
  type        = string
  default     = "db.r7g.large"

  validation {
    condition     = can(regex("^db\\.", var.instance_class))
    error_message = "instance_class must start with 'db.'."
  }
}

variable "allocated_storage" {
  description = "Initial gp3 storage in GiB."
  type        = number
  default     = 100
}

variable "max_allocated_storage" {
  description = "Storage autoscaling ceiling in GiB."
  type        = number
  default     = 1000
}

variable "multi_az" {
  description = "Synchronous standby in another AZ (required for prod)."
  type        = bool
  default     = true
}

variable "backup_retention_days" {
  description = "Automated backup retention = PITR window."
  type        = number
  default     = 14

  validation {
    condition     = var.backup_retention_days >= 7 && var.backup_retention_days <= 35
    error_message = "Retention must be 7-35 days."
  }
}

variable "deletion_protection" {
  description = "Block accidental deletion."
  type        = bool
  default     = true
}

variable "kms_key_arn" {
  description = "KMS key for storage, Performance Insights and the master-user secret."
  type        = string
}

variable "enable_cross_region_backups" {
  description = "Replicate automated backups to the DR region (eu-west-1) for regional DR."
  type        = bool
  default     = true
}

variable "dr_kms_key_arn" {
  description = "KMS key ARN in the DR region for replicated backups (required when cross-region backups are enabled)."
  type        = string
  default     = null
}

variable "tags" {
  description = "Tags applied to all resources."
  type        = map(string)
  default     = {}
}
