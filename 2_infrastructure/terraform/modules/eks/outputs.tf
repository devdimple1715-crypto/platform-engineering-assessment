output "cluster_name" {
  description = "EKS cluster name."
  value       = aws_eks_cluster.this.name
}

output "cluster_arn" {
  description = "EKS cluster ARN."
  value       = aws_eks_cluster.this.arn
}

output "cluster_endpoint" {
  description = "Kubernetes API endpoint."
  value       = aws_eks_cluster.this.endpoint
}

output "cluster_certificate_authority_data" {
  description = "Base64 cluster CA."
  value       = aws_eks_cluster.this.certificate_authority[0].data
}

output "cluster_primary_security_group_id" {
  description = "EKS-managed cluster security group."
  value       = aws_eks_cluster.this.vpc_config[0].cluster_security_group_id
}

output "oidc_issuer_url" {
  description = "Cluster OIDC issuer (for IRSA where Pod Identity is unsupported)."
  value       = aws_eks_cluster.this.identity[0].oidc[0].issuer
}

output "karpenter_node_role_name" {
  description = "IAM role name referenced by Karpenter EC2NodeClass .spec.role."
  value       = aws_iam_role.karpenter_node.name
}

output "karpenter_interruption_queue" {
  description = "SQS queue name for Karpenter settings.interruptionQueue."
  value       = aws_sqs_queue.karpenter.name
}

output "pod_subnet_ids_by_az" {
  description = "Pass-through for rendering ENIConfig objects (one per AZ)."
  value       = var.pod_subnet_ids_by_az
}

output "oidc_provider_arn" {
  description = "IAM OIDC provider ARN for IRSA."
  value       = aws_iam_openid_connect_provider.this.arn
}
