output "tenant" {
  description = "Tenant name."
  value       = var.tenant.name
}

output "kms_key_arn" {
  description = "Tenant KMS key ARN (used in the S3 bucket policy to enforce per-prefix encryption)."
  value       = aws_kms_key.tenant.arn
}

output "workload_role_arn" {
  description = "Pod Identity role for <tenant>-workload ServiceAccount."
  value       = aws_iam_role.workload.arn
}

output "secrets_role_arn" {
  description = "IRSA role for the tenant's External Secrets SecretStore."
  value       = aws_iam_role.secrets.arn
}

output "db_secret_arn" {
  description = "Secrets Manager ARN of the tenant DB credentials (null if no DB)."
  value       = try(aws_secretsmanager_secret.db[0].arn, null)
}
