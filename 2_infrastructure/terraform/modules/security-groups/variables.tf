variable "name" {
  description = "Name prefix for security groups."
  type        = string
}

variable "cluster_name" {
  description = "EKS cluster name; node SG gets the karpenter.sh/discovery tag so Karpenter attaches it."
  type        = string
}

variable "vpc_id" {
  description = "VPC ID."
  type        = string
}

variable "vpc_cidr" {
  description = "Primary VPC CIDR."
  type        = string
}

variable "pod_cidr" {
  description = "Secondary pod CIDR (ALB IP-mode targets live here)."
  type        = string
}

variable "admin_cidrs" {
  description = "CIDRs (VPN / bastion / CI runners) allowed to reach the private EKS API endpoint on 443."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for c in var.admin_cidrs : can(cidrhost(c, 0)) && c != "0.0.0.0/0"])
    error_message = "admin_cidrs must be valid CIDRs and must not be 0.0.0.0/0."
  }
}

variable "tags" {
  description = "Tags applied to every security group."
  type        = map(string)
  default     = {}
}
