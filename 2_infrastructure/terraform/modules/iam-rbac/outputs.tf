output "tenant_permissions_boundary_arn" {
  description = "ARN of the tenant permissions boundary policy."
  value       = aws_iam_policy.tenant_boundary.arn
}

output "break_glass_role_arn" {
  description = "Break-glass admin role (MFA required, use is paged)."
  value       = aws_iam_role.break_glass.arn
}

output "break_glass_event_rule_name" {
  description = "EventBridge rule that fires when break-glass is assumed."
  value       = aws_cloudwatch_event_rule.break_glass_used.name
}

output "security_alerts_topic_arn" {
  description = "SNS topic for security alerts; subscribe the paging tool here."
  value       = aws_sns_topic.security_alerts.arn
}
