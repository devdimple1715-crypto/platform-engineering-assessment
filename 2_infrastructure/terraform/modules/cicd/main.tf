############################################
# CI/CD infrastructure: GitHub Actions -> (OIDC, no static keys) -> AWS
#   build -> scan -> sign (cosign/KMS) -> push ECR -> bump tag in deploy repo -> ArgoCD syncs
############################################

data "aws_partition" "current" {}
data "aws_caller_identity" "current" {}

locals {
  partition  = data.aws_partition.current.partition
  account_id = data.aws_caller_identity.current.account_id

  repos = merge([
    for tenant, cfg in var.tenants : {
      for repo in cfg.ecrRepositories : "${tenant}/${repo}" => {
        tenant     = tenant
        costCenter = cfg.costCenter
      }
    }
  ]...)

  github_oidc_url = "https://token.actions.githubusercontent.com"
  github_oidc_arn = var.create_github_oidc_provider ? aws_iam_openid_connect_provider.github[0].arn : "arn:${local.partition}:iam::${local.account_id}:oidc-provider/token.actions.githubusercontent.com"
}

############################################
# GitHub OIDC identity provider
############################################
resource "aws_iam_openid_connect_provider" "github" {
  count = var.create_github_oidc_provider ? 1 : 0

  url            = local.github_oidc_url
  client_id_list = ["sts.amazonaws.com"]
  tags           = var.tags
}

############################################
# ECR: one repo per tenant service, namespaced <tenant>/<repo>
############################################
resource "aws_ecr_repository" "this" {
  for_each = local.repos

  name                 = each.key
  image_tag_mutability = "IMMUTABLE"

  image_scanning_configuration {
    scan_on_push = true
  }

  encryption_configuration {
    encryption_type = "KMS"
    kms_key         = var.ecr_kms_key_arn
  }

  tags = merge(var.tags, { tenant = each.value.tenant, "cost-center" = each.value.costCenter })
}

resource "aws_ecr_lifecycle_policy" "this" {
  for_each = aws_ecr_repository.this

  repository = each.value.name
  policy = jsonencode({
    rules = [
      {
        rulePriority = 1
        description  = "Expire untagged images"
        selection = {
          tagStatus   = "untagged"
          countType   = "sinceImagePushed"
          countUnit   = "days"
          countNumber = var.untagged_expiry_days
        }
        action = { type = "expire" }
      },
      {
        rulePriority = 2
        description  = "Expire PR / branch builds after 14 days"
        selection = {
          tagStatus     = "tagged"
          tagPrefixList = ["pr-", "branch-"]
          countType     = "sinceImagePushed"
          countUnit     = "days"
          countNumber   = 14
        }
        action = { type = "expire" }
      },
      {
        rulePriority = 3
        description  = "Keep last N release images"
        selection = {
          tagStatus   = "any"
          countType   = "imageCountMoreThan"
          countNumber = var.image_retention_count
        }
        action = { type = "expire" }
      },
    ]
  })
}

# Enhanced scanning (Amazon Inspector) continuously re-scans images for new CVEs.
resource "aws_ecr_registry_scanning_configuration" "this" {
  scan_type = "ENHANCED"

  rule {
    scan_frequency = "CONTINUOUS_SCAN"
    repository_filter {
      filter      = "*"
      filter_type = "WILDCARD"
    }
  }
}

############################################
# Image signing key (cosign with awskms://) — verified at admission by Kyverno.
############################################
data "aws_iam_policy_document" "cosign_key" {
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
    sid       = "CIRolesSign"
    actions   = ["kms:Sign", "kms:GetPublicKey", "kms:DescribeKey"]
    resources = ["*"]
    principals {
      type        = "AWS"
      identifiers = [for r in aws_iam_role.ci : r.arn]
    }
  }

  statement {
    sid       = "AnyAccountPrincipalVerify"
    actions   = ["kms:GetPublicKey", "kms:Verify", "kms:DescribeKey"]
    resources = ["*"]
    principals {
      type        = "AWS"
      identifiers = ["arn:${local.partition}:iam::${local.account_id}:root"]
    }
  }
}

resource "aws_kms_key" "cosign" {
  description              = "${var.name} cosign image-signing key"
  policy                   = data.aws_iam_policy_document.cosign_key.json
  customer_master_key_spec = "ECC_NIST_P256"
  key_usage                = "SIGN_VERIFY"
  deletion_window_in_days  = 30
  tags                     = var.tags
}

resource "aws_kms_alias" "cosign" {
  name          = "alias/${var.name}/cosign"
  target_key_id = aws_kms_key.cosign.key_id
}

############################################
# Per-tenant CI role: assumable ONLY by that tenant's GitHub repos on the deploy
# branch (or tags), can push ONLY to that tenant's ECR repos / artifact prefix.
############################################
data "aws_iam_policy_document" "ci_assume" {
  for_each = var.tenants

  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [local.github_oidc_arn]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringLike"
      variable = "token.actions.githubusercontent.com:sub"
      values = flatten([
        for r in each.value.githubRepositories : [
          "repo:${r}:ref:${each.value.deployBranchPattern}",
          "repo:${r}:ref:refs/tags/v*",
        ]
      ])
    }
  }
}

resource "aws_iam_role" "ci" {
  for_each = var.tenants

  name                 = "${var.name}-ci-${each.key}"
  assume_role_policy   = data.aws_iam_policy_document.ci_assume[each.key].json
  permissions_boundary = var.permissions_boundary_arn
  max_session_duration = 3600
  tags                 = merge(var.tags, { tenant = each.key, "cost-center" = each.value.costCenter })
}

data "aws_iam_policy_document" "ci" {
  for_each = var.tenants

  statement {
    sid       = "EcrAuth"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }

  statement {
    sid = "PushOwnRepos"
    actions = [
      "ecr:BatchCheckLayerAvailability", "ecr:BatchGetImage", "ecr:CompleteLayerUpload",
      "ecr:DescribeImages", "ecr:DescribeImageScanFindings", "ecr:GetDownloadUrlForLayer",
      "ecr:InitiateLayerUpload", "ecr:PutImage", "ecr:UploadLayerPart",
    ]
    resources = ["arn:${local.partition}:ecr:*:${local.account_id}:repository/${each.key}/*"]
  }

  statement {
    sid       = "WriteOwnArtifacts"
    actions   = ["s3:PutObject", "s3:GetObject"]
    resources = ["${var.artifact_bucket_arn}/tenants/${each.key}/*"]
  }

  statement {
    sid       = "SignImages"
    actions   = ["kms:Sign", "kms:GetPublicKey", "kms:DescribeKey"]
    resources = [aws_kms_key.cosign.arn]
  }
}

resource "aws_iam_role_policy" "ci" {
  for_each = var.tenants

  name   = "ci-${each.key}"
  role   = aws_iam_role.ci[each.key].id
  policy = data.aws_iam_policy_document.ci[each.key].json
}
