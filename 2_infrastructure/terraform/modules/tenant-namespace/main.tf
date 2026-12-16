############################################
# AWS-side resources for ONE tenant (team). Kubernetes-side objects (Namespace,
# quotas, NetworkPolicies, RBAC, AppProject) are rendered by ArgoCD from the same
# tenant YAML via the tenant Helm chart (2_infrastructure/k8s/charts/tenant).
############################################

data "aws_partition" "current" {}
data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

locals {
  name       = var.tenant.name
  partition  = data.aws_partition.current.partition
  account_id = data.aws_caller_identity.current.account_id
  region     = data.aws_region.current.region
  oidc_host  = replace(var.cluster_oidc_issuer_url, "https://", "")

  # Cost allocation tags (activate 'tenant' + 'cost-center' in Billing -> Cost allocation tags)
  tags = merge(var.tags, {
    tenant        = local.name
    "cost-center" = var.tenant.costCenter
    compliance    = var.tenant.compliance
  })

  secret_prefix = "tenants/${local.name}/"
}

############################################
# Per-tenant KMS key: S3 prefix objects, Secrets Manager secrets, (optionally) EBS.
############################################
data "aws_iam_policy_document" "kms" {
  # checkov:skip=CKV_AWS_109: key policy - Resource "*" means this key only
  # checkov:skip=CKV_AWS_111: key policy - Resource "*" means this key only
  # checkov:skip=CKV_AWS_356: key policy - Resource "*" means this key only
  statement {
    sid       = "AccountAdmin"
    actions   = ["kms:*"]
    resources = ["*"]
    principals {
      type        = "AWS"
      identifiers = ["arn:${local.partition}:iam::${local.account_id}:root"]
    }
  }

  statement {
    sid       = "TenantRolesUseKey"
    actions   = ["kms:Decrypt", "kms:Encrypt", "kms:GenerateDataKey*", "kms:DescribeKey"]
    resources = ["*"]
    principals {
      type        = "AWS"
      identifiers = [aws_iam_role.workload.arn, aws_iam_role.secrets.arn]
    }
  }
}

resource "aws_kms_key" "tenant" {
  description             = "Tenant ${local.name} data key"
  enable_key_rotation     = true
  deletion_window_in_days = 30
  tags                    = local.tags
}

resource "aws_kms_key_policy" "tenant" {
  key_id = aws_kms_key.tenant.id
  policy = data.aws_iam_policy_document.kms.json
}

resource "aws_kms_alias" "tenant" {
  name          = "alias/${var.platform_name}/tenant/${local.name}"
  target_key_id = aws_kms_key.tenant.key_id
}

############################################
# Workload role (EKS Pod Identity). Trust restricted to this tenant's namespace
# via the session tags Pod Identity injects. Tagged tenant=<name> for ABAC.
############################################
data "aws_iam_policy_document" "workload_assume" {
  statement {
    actions = ["sts:AssumeRole", "sts:TagSession"]
    principals {
      type        = "Service"
      identifiers = ["pods.eks.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:RequestTag/kubernetes-namespace"
      values   = [local.name]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:RequestTag/eks-cluster-name"
      values   = [var.cluster_name]
    }
  }
}

resource "aws_iam_role" "workload" {
  name                 = "${var.platform_name}-tenant-${local.name}-workload"
  assume_role_policy   = data.aws_iam_policy_document.workload_assume.json
  permissions_boundary = var.permissions_boundary_arn
  max_session_duration = 3600
  tags                 = local.tags
}

data "aws_iam_policy_document" "workload" {
  statement {
    sid       = "ListOwnPrefix"
    actions   = ["s3:ListBucket"]
    resources = [var.tenant_data_bucket_arn]
    condition {
      test     = "StringLike"
      variable = "s3:prefix"
      values   = ["tenants/${local.name}/*"]
    }
  }

  statement {
    sid       = "ReadWriteOwnPrefix"
    actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
    resources = ["${var.tenant_data_bucket_arn}/tenants/${local.name}/*"]
  }

  statement {
    sid       = "UseTenantKey"
    actions   = ["kms:Decrypt", "kms:Encrypt", "kms:GenerateDataKey*"]
    resources = [aws_kms_key.tenant.arn]
  }
}

resource "aws_iam_role_policy" "workload" {
  name   = "tenant-${local.name}"
  role   = aws_iam_role.workload.id
  policy = data.aws_iam_policy_document.workload.json
}

resource "aws_eks_pod_identity_association" "workload" {
  cluster_name    = var.cluster_name
  namespace       = local.name
  service_account = "${local.name}-workload"
  role_arn        = aws_iam_role.workload.arn
  tags            = local.tags
}

############################################
# External Secrets role (IRSA): a namespaced SecretStore in the tenant namespace
# authenticates with its own ServiceAccount token, so ESO can never read another
# tenant's secrets even though the controller is shared.
############################################
data "aws_iam_policy_document" "secrets_assume" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [var.oidc_provider_arn]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.oidc_host}:sub"
      values   = ["system:serviceaccount:${local.name}:external-secrets"]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.oidc_host}:aud"
      values   = ["sts.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "secrets" {
  name                 = "${var.platform_name}-tenant-${local.name}-secrets"
  assume_role_policy   = data.aws_iam_policy_document.secrets_assume.json
  permissions_boundary = var.permissions_boundary_arn
  tags                 = local.tags
}

data "aws_iam_policy_document" "secrets" {
  statement {
    sid       = "ReadOwnSecrets"
    actions   = ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret", "secretsmanager:ListSecretVersionIds"]
    resources = ["arn:${local.partition}:secretsmanager:${local.region}:${local.account_id}:secret:${local.secret_prefix}*"]
  }

  statement {
    sid       = "DecryptWithTenantKey"
    actions   = ["kms:Decrypt"]
    resources = [aws_kms_key.tenant.arn]
  }
}

resource "aws_iam_role_policy" "secrets" {
  name   = "tenant-${local.name}-secrets"
  role   = aws_iam_role.secrets.id
  policy = data.aws_iam_policy_document.secrets.json
}

############################################
# Human access: the team's SSO role -> Kubernetes group tenant:<name>:developers.
# The group is bound to a namespaced Role by the tenant chart (no cluster scope).
############################################
resource "aws_eks_access_entry" "team" {
  cluster_name      = var.cluster_name
  principal_arn     = var.tenant.owners.ssoRoleArn
  type              = "STANDARD"
  kubernetes_groups = ["tenant:${local.name}:developers"]
  tags              = local.tags
}

resource "aws_eks_access_entry" "viewers" {
  for_each = toset(var.tenant.viewerRoles)

  cluster_name      = var.cluster_name
  principal_arn     = each.value
  type              = "STANDARD"
  kubernetes_groups = ["tenant:${local.name}:viewers"]
  tags              = local.tags
}

############################################
# Database credentials (database-per-tenant on the shared RDS instance).
# Password is EPHEMERAL + written with a write-only argument => never in tfstate.
# The platform db-provisioner Job creates the DB/role from this secret.
############################################
ephemeral "random_password" "db" {
  count = var.tenant.database.enabled ? 1 : 0

  length           = 32
  special          = true
  override_special = "!#%*-_=+"
}

resource "aws_secretsmanager_secret" "db" {
  # checkov:skip=CKV2_AWS_57: rotation via secret_string_wo_version bump + db-provisioner; managed rotation Lambda is a tracked follow-up (SECURITY.md)
  count = var.tenant.database.enabled ? 1 : 0

  name                    = "${local.secret_prefix}rds"
  description             = "PostgreSQL credentials for tenant ${local.name}"
  kms_key_id              = aws_kms_key.tenant.arn
  recovery_window_in_days = 7
  tags                    = local.tags
}

resource "aws_secretsmanager_secret_version" "db" {
  count = var.tenant.database.enabled ? 1 : 0

  secret_id = aws_secretsmanager_secret.db[0].id
  secret_string_wo = jsonencode({
    engine   = "postgres"
    host     = var.rds_endpoint
    port     = 5432
    dbname   = replace(local.name, "-", "_")
    username = "${replace(local.name, "-", "_")}_app"
    password = ephemeral.random_password.db[0].result
  })
  # Bump to rotate (or enable Secrets Manager rotation Lambda in prod).
  secret_string_wo_version = 1
}
