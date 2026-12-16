output "alb_sg_id" {
  description = "Security group for public ALBs."
  value       = aws_security_group.alb.id
}

output "node_sg_id" {
  description = "Security group for worker nodes and pod ENIs."
  value       = aws_security_group.nodes.id
}

output "cluster_sg_id" {
  description = "Additional security group for the EKS control plane."
  value       = aws_security_group.cluster.id
}

output "rds_sg_id" {
  description = "Security group for RDS."
  value       = aws_security_group.rds.id
}
