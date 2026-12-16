variable "name" {
  description = "Platform/environment prefix."
  type        = string
}

variable "allowed_regions" {
  description = "Regions tenant roles may act in (primary + DR)."
  type        = list(string)
  default     = ["eu-central-1", "eu-west-1"]
}

variable "break_glass_principal_arns" {
  description = "IAM principals (e.g. platform lead SSO roles) allowed to assume the break-glass role with MFA."
  type        = list(string)
  default     = []
}

variable "security_alert_emails" {
  description = "On-call mailboxes notified when break-glass is used (each must confirm the SNS subscription)."
  type        = list(string)
  default     = []
}

variable "tags" {
  description = "Tags applied to all resources."
  type        = map(string)
  default     = {}
}
