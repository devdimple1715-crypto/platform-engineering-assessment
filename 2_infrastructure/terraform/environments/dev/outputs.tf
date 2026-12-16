output "cluster_name" {
  description = "EKS cluster name."
  value       = module.eks.cluster_name
}

output "cluster_endpoint" {
  description = "EKS API endpoint (private)."
  value       = module.eks.cluster_endpoint
}

output "kubeconfig_command" {
  description = "Command to configure kubectl."
  value       = "aws eks update-kubeconfig --name ${module.eks.cluster_name} --region ${var.region}"
}

output "karpenter_node_role_name" {
  description = "Set as EC2NodeClass .spec.role."
  value       = module.eks.karpenter_node_role_name
}

output "pod_subnet_ids_by_az" {
  description = "For ENIConfig rendering."
  value       = module.vpc.pod_subnet_ids_by_az
}

output "node_security_group_id" {
  description = "For ENIConfig rendering."
  value       = module.security_groups.node_sg_id
}

output "waf_acl_arn" {
  description = "Use in Ingress annotation alb.ingress.kubernetes.io/wafv2-acl-arn."
  value       = aws_wafv2_web_acl.ingress.arn
}

output "rds_endpoint" {
  description = "RDS writer endpoint."
  value       = module.rds.endpoint
}

output "buckets" {
  description = "S3 bucket names."
  value       = module.s3.bucket_names
}

output "ecr_repositories" {
  description = "Tenant ECR repositories."
  value       = module.cicd.ecr_repository_urls
}

output "tenant_ci_role_arns" {
  description = "Per-tenant CI role ARNs for GitHub Actions."
  value       = module.cicd.ci_role_arns
}

output "tenant_workload_role_arns" {
  description = "Per-tenant Pod Identity workload role ARNs."
  value       = { for k, t in module.tenant : k => t.workload_role_arn }
}
