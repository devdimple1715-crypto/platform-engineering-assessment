output "tenant_permissions_boundary_arn" {
  description = "ARN of the tenant permissions boundary policy."
  value       = aws_iam_policy.tenant_boundary.arn
}

output "break_glass_role_arn" {
  description = "Break-glass admin role (MFA required, use is paged)."
  value       = aws_iam_role.break_glass.arn
}

output "break_glass_event_rule_name" {
  description = "EventBridge rule to target with the on-call SNS topic / New Relic webhook."
  value       = aws_cloudwatch_event_rule.break_glass_used.name
}
