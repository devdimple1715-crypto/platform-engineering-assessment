output "endpoint" {
  description = "Writer endpoint hostname."
  value       = aws_db_instance.this.address
}

output "port" {
  description = "PostgreSQL port."
  value       = aws_db_instance.this.port
}

output "instance_arn" {
  description = "RDS instance ARN."
  value       = aws_db_instance.this.arn
}

output "master_user_secret_arn" {
  description = "Secrets Manager ARN of the RDS-managed master credentials (platform db-provisioner only)."
  value       = aws_db_instance.this.master_user_secret[0].secret_arn
}
