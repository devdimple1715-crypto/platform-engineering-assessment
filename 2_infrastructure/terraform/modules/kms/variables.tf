variable "name" {
  description = "Name prefix used for KMS aliases (alias/<name>/<purpose>)."
  type        = string
}

variable "keys" {
  description = "Set of key purposes to create. 'logs' is granted to the CloudWatch Logs service principal."
  type        = set(string)
  default     = ["eks", "logs", "rds", "artifacts", "backup"]
}

variable "deletion_window_in_days" {
  description = "Waiting period before a scheduled key deletion completes."
  type        = number
  default     = 30

  validation {
    condition     = var.deletion_window_in_days >= 7 && var.deletion_window_in_days <= 30
    error_message = "Must be between 7 and 30 days."
  }
}

variable "tags" {
  description = "Tags applied to keys."
  type        = map(string)
  default     = {}
}
