############################################
# Cluster-scoped human access via EKS Access Entries (no aws-auth ConfigMap).
# Tenant (namespace-scoped) access entries are created by the tenant-namespace module.
############################################

resource "aws_eks_access_entry" "platform_admin" {
  for_each = toset(var.platform_admin_role_arns)

  cluster_name  = aws_eks_cluster.this.name
  principal_arn = each.value
  type          = "STANDARD"
  tags          = var.tags
}

resource "aws_eks_access_policy_association" "platform_admin" {
  for_each = toset(var.platform_admin_role_arns)

  cluster_name  = aws_eks_cluster.this.name
  principal_arn = each.value
  policy_arn    = "arn:${local.partition}:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy"

  access_scope {
    type = "cluster"
  }

  depends_on = [aws_eks_access_entry.platform_admin]
}

resource "aws_eks_access_entry" "platform_viewer" {
  for_each = toset(var.platform_viewer_role_arns)

  cluster_name  = aws_eks_cluster.this.name
  principal_arn = each.value
  type          = "STANDARD"
  # Binds the platform-sre ClusterRole (k8s/platform/rbac): CRD reads + cordon/drain.
  kubernetes_groups = ["platform:sre"]
  tags              = var.tags
}

resource "aws_eks_access_policy_association" "platform_viewer" {
  for_each = toset(var.platform_viewer_role_arns)

  cluster_name  = aws_eks_cluster.this.name
  principal_arn = each.value
  policy_arn    = "arn:${local.partition}:eks::aws:cluster-access-policy/AmazonEKSViewPolicy"

  access_scope {
    type = "cluster"
  }

  depends_on = [aws_eks_access_entry.platform_viewer]
}

############################################
# IAM OIDC provider (IRSA). Pod Identity is the default for workloads; IRSA is kept
# for External Secrets SecretStores, whose JWT auth needs a per-namespace SA token.
############################################
resource "aws_iam_openid_connect_provider" "this" {
  url            = aws_eks_cluster.this.identity[0].oidc[0].issuer
  client_id_list = ["sts.amazonaws.com"]
  tags           = var.tags
}
