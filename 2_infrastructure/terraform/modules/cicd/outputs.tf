output "ecr_repository_urls" {
  description = "Map <tenant>/<repo> -> ECR repository URL."
  value       = { for k, r in aws_ecr_repository.this : k => r.repository_url }
}

output "ci_role_arns" {
  description = "Map tenant -> IAM role ARN to set as `role-to-assume` in GitHub Actions."
  value       = { for k, r in aws_iam_role.ci : k => r.arn }
}

output "cosign_key_alias" {
  description = "KMS alias used by cosign (awskms:///alias/...)."
  value       = aws_kms_alias.cosign.name
}

output "cosign_key_arn" {
  description = "KMS key ARN used to sign images (read by Kyverno to verify them)."
  value       = aws_kms_key.cosign.arn
}
