variable "aws_account_id" {
  description = "Target AWS account ID (guard rail: provider refuses any other account)."
  type        = string

  validation {
    condition     = can(regex("^[0-9]{12}$", var.aws_account_id))
    error_message = "Must be a 12-digit account ID."
  }
}

variable "environment" {
  description = "Environment name."
  type        = string

  validation {
    condition     = contains(["dev", "staging", "prod"], var.environment)
    error_message = "environment must be dev, staging or prod."
  }
}

variable "region" {
  description = "Primary region."
  type        = string
  default     = "eu-central-1"
}

variable "dr_region" {
  description = "Disaster-recovery region."
  type        = string
  default     = "eu-west-1"
}

variable "org_prefix" {
  description = "Short org prefix for globally unique names (S3)."
  type        = string
}

variable "vpc_cidr" {
  description = "Primary VPC CIDR."
  type        = string
  default     = "10.0.0.0/16"
}

variable "pod_cidr" {
  description = "Secondary pod CIDR (VPC CNI custom networking)."
  type        = string
  default     = "100.64.0.0/16"
}

variable "single_nat_gateway" {
  description = "Use one NAT GW instead of one per AZ (dev cost saving)."
  type        = bool
  default     = false
}

variable "kubernetes_version" {
  description = "EKS version."
  type        = string
  default     = "1.34"
}

variable "endpoint_public_access" {
  description = "Expose EKS API publicly (restricted CIDRs)."
  type        = bool
  default     = false
}

variable "endpoint_public_access_cidrs" {
  description = "CIDRs for the public EKS endpoint, if enabled."
  type        = list(string)
  default     = []
}

variable "admin_cidrs" {
  description = "VPN / CI runner CIDRs that may reach the private EKS endpoint."
  type        = list(string)
  default     = []
}

variable "core_node_instance_types" {
  description = "Core node group instance types."
  type        = list(string)
  default     = ["m7g.large"]
}

variable "core_node_scaling" {
  description = "Core node group sizing."
  type = object({
    min     = number
    desired = number
    max     = number
  })
  default = { min = 3, desired = 3, max = 6 }
}

variable "platform_admin_role_arns" {
  description = "SSO roles with cluster-admin."
  type        = list(string)
  default     = []
}

variable "platform_viewer_role_arns" {
  description = "SSO roles with cluster-wide read."
  type        = list(string)
  default     = []
}

variable "break_glass_principal_arns" {
  description = "Principals allowed to assume break-glass (with MFA)."
  type        = list(string)
  default     = []
}

variable "security_alert_emails" {
  description = "On-call mailboxes notified when break-glass is used."
  type        = list(string)
  default     = []
}

variable "rds_instance_class" {
  description = "RDS instance class."
  type        = string
  default     = "db.r7g.large"
}

variable "rds_multi_az" {
  description = "RDS Multi-AZ."
  type        = bool
  default     = true
}

variable "rds_backup_retention_days" {
  description = "RDS PITR window (days)."
  type        = number
  default     = 14
}

variable "enable_dr_replication" {
  description = "Enable S3 CRR + RDS backup replication to the DR region."
  type        = bool
  default     = true
}

variable "tenants_dir" {
  description = "Directory containing tenant onboarding YAML files."
  type        = string
  default     = "../../../tenants"
}

variable "bootstrap_cluster" {
  description = "Install Karpenter + ArgoCD via Helm (needs network access to the private API)."
  type        = bool
  default     = true
}

variable "platform_git_repo" {
  description = "Git repository ArgoCD reconciles the platform from."
  type        = string
  default     = "https://github.com/example-org/platform.git"
}
