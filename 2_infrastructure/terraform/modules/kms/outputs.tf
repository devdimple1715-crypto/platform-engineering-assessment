output "key_arns" {
  description = "Map purpose -> KMS key ARN."
  value       = { for k, v in aws_kms_key.this : k => v.arn }
}
