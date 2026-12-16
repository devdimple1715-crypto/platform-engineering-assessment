variable "name" {
  description = "Name prefix for all VPC resources (e.g. platform-prod)."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9-]{3,32}$", var.name))
    error_message = "name must be 3-32 chars of lowercase letters, digits and hyphens."
  }
}

variable "cluster_name" {
  description = "EKS cluster name; used for subnet discovery tags (ELB + Karpenter)."
  type        = string
}

variable "vpc_cidr" {
  description = "Primary VPC CIDR. A /16 is recommended; node and service subnets are carved from it."
  type        = string
  default     = "10.0.0.0/16"

  validation {
    condition     = can(cidrhost(var.vpc_cidr, 0)) && tonumber(split("/", var.vpc_cidr)[1]) <= 16
    error_message = "vpc_cidr must be a valid IPv4 CIDR of /16 or larger."
  }
}

variable "pod_cidr" {
  description = "Secondary (RFC 6598 CGNAT) CIDR attached to the VPC for pod IPs via VPC CNI custom networking. Avoids IP exhaustion as tenants grow."
  type        = string
  default     = "100.64.0.0/16"

  validation {
    condition     = can(cidrhost(var.pod_cidr, 0))
    error_message = "pod_cidr must be a valid IPv4 CIDR."
  }
}

variable "azs" {
  description = "Exactly three availability zones (eu-central-1a/b/c)."
  type        = list(string)
  default     = ["eu-central-1a", "eu-central-1b", "eu-central-1c"]

  validation {
    condition     = length(var.azs) == 3
    error_message = "The platform is designed for exactly 3 AZs."
  }
}

variable "single_nat_gateway" {
  description = "true = one shared NAT GW (cheaper, dev only; AZ failure breaks egress). false = one NAT GW per AZ (prod)."
  type        = bool
  default     = false
}

variable "interface_endpoints" {
  description = "AWS services to expose through interface VPC endpoints (keeps traffic off NAT and the internet)."
  type        = list(string)
  default = [
    "ecr.api", "ecr.dkr", "sts", "secretsmanager", "logs", "monitoring",
    "ec2", "elasticloadbalancing", "sqs", "eks", "eks-auth", "kms",
    "s3", # private IPs, so tenant NetworkPolicies can allow S3 by VPC CIDR (the gateway endpoint uses public IPs)
  ]
}

variable "flow_logs_retention_days" {
  description = "CloudWatch retention for VPC flow logs."
  type        = number
  default     = 365

  validation {
    condition     = contains([1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288, 3653], var.flow_logs_retention_days)
    error_message = "Must be a CloudWatch-supported retention value."
  }
}

variable "kms_key_arn" {
  description = "KMS key ARN used to encrypt the flow-log log group."
  type        = string
}

variable "tags" {
  description = "Tags applied to every resource (must include cost-allocation tags)."
  type        = map(string)
  default     = {}
}
