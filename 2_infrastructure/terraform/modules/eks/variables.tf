variable "cluster_name" {
  description = "EKS cluster name."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{2,38}$", var.cluster_name))
    error_message = "cluster_name must start with a letter, 3-39 chars, lowercase/digits/hyphens."
  }
}

variable "kubernetes_version" {
  description = "EKS Kubernetes minor version. Keep within EKS standard support to avoid extended-support fees."
  type        = string
  default     = "1.34"

  validation {
    condition     = can(regex("^1\\.[0-9]{2}$", var.kubernetes_version))
    error_message = "Use the form 1.NN."
  }
}

variable "control_plane_subnet_ids" {
  description = "Intra subnets for the control-plane ENIs."
  type        = list(string)
}

variable "node_subnet_ids" {
  description = "Private subnets for the core managed node group."
  type        = list(string)
}

variable "pod_subnet_ids_by_az" {
  description = "AZ -> pod subnet ID map (secondary CIDR), surfaced as an output for ENIConfig rendering."
  type        = map(string)
}

variable "cluster_security_group_id" {
  description = "Additional SG attached to control-plane ENIs."
  type        = string
}

variable "node_security_group_id" {
  description = "SG attached to nodes (and pod ENIs via ENIConfig)."
  type        = string
}

variable "endpoint_public_access" {
  description = "Expose the EKS API publicly. Keep false in prod (access via VPN/CI runners in-VPC)."
  type        = bool
  default     = false
}

variable "endpoint_public_access_cidrs" {
  description = "CIDRs allowed to the public endpoint when enabled."
  type        = list(string)
  default     = []

  validation {
    condition     = !contains(var.endpoint_public_access_cidrs, "0.0.0.0/0")
    error_message = "Never open the API server to 0.0.0.0/0."
  }
}

variable "kms_key_arn" {
  description = "KMS key used for Kubernetes Secrets envelope encryption."
  type        = string
}

variable "logs_kms_key_arn" {
  description = "KMS key for the control-plane log group."
  type        = string
}

variable "log_retention_days" {
  description = "Control-plane log retention in days (audit logs: 1 year)."
  type        = number
  default     = 365
}

variable "core_node_instance_types" {
  description = "Instance types for the core (platform add-ons) managed node group. Graviton by default for price/perf."
  type        = list(string)
  default     = ["m7g.large"]
}

variable "core_node_scaling" {
  description = "Core node group min/desired/max. Min 3 = one per AZ for HA of platform add-ons."
  type = object({
    min     = number
    desired = number
    max     = number
  })
  default = { min = 3, desired = 3, max = 6 }

  validation {
    condition     = var.core_node_scaling.min <= var.core_node_scaling.desired && var.core_node_scaling.desired <= var.core_node_scaling.max
    error_message = "Require min <= desired <= max."
  }
}

variable "platform_admin_role_arns" {
  description = "IAM role ARNs (SSO permission sets) granted cluster-admin via EKS Access Entries."
  type        = list(string)
  default     = []
}

variable "platform_viewer_role_arns" {
  description = "IAM role ARNs granted cluster-wide read-only (e.g. SRE on-call, auditors)."
  type        = list(string)
  default     = []
}

variable "tags" {
  description = "Tags applied to all resources."
  type        = map(string)
  default     = {}
}
