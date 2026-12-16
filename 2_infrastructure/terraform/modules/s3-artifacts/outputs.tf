output "bucket_arns" {
  description = "Map purpose -> bucket ARN (artifacts, tenant-data, velero, access-logs)."
  value       = { for k, b in aws_s3_bucket.this : k => b.arn }
}

output "bucket_names" {
  description = "Map purpose -> bucket name."
  value       = { for k, b in aws_s3_bucket.this : k => b.id }
}

output "replica_bucket_arns" {
  description = "Map purpose -> DR replica bucket ARN (eu-west-1)."
  value       = { for k, b in aws_s3_bucket.replica : k => b.arn }
}

output "dr_kms_key_arn" {
  description = "KMS key in the DR region (also usable for RDS backup replication)."
  value       = try(aws_kms_key.dr[0].arn, null)
}
