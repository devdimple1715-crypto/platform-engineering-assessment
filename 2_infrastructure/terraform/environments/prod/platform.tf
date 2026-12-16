############################################
# Edge: AWS WAF (regional) attached to the shared ALB by the AWS Load Balancer
# Controller via Ingress annotation alb.ingress.kubernetes.io/wafv2-acl-arn.
############################################
resource "aws_wafv2_web_acl" "ingress" {
  name        = "${local.name}-ingress"
  description = "Shared tenant ingress protection"
  scope       = "REGIONAL"

  default_action {
    allow {}
  }

  dynamic "rule" {
    for_each = {
      AWSManagedRulesAmazonIpReputationList = 10
      AWSManagedRulesCommonRuleSet          = 20
      AWSManagedRulesSQLiRuleSet            = 40
    }
    content {
      name     = rule.key
      priority = rule.value
      override_action {
        none {}
      }
      statement {
        managed_rule_group_statement {
          name        = rule.key
          vendor_name = "AWS"
        }
      }
      visibility_config {
        cloudwatch_metrics_enabled = true
        metric_name                = rule.key
        sampled_requests_enabled   = true
      }
    }
  }

  # Includes Log4JRCE (CVE-2021-44228) protection.
  rule {
    name     = "AWSManagedRulesKnownBadInputsRuleSet"
    priority = 30
    override_action {
      none {}
    }
    statement {
      managed_rule_group_statement {
        name        = "AWSManagedRulesKnownBadInputsRuleSet"
        vendor_name = "AWS"
      }
    }
    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "AWSManagedRulesKnownBadInputsRuleSet"
      sampled_requests_enabled   = true
    }
  }

  rule {
    name     = "rate-limit-per-ip"
    priority = 100
    action {
      block {}
    }
    statement {
      rate_based_statement {
        limit              = 2000 # requests / 5 min / IP
        aggregate_key_type = "IP"
      }
    }
    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "rate-limit-per-ip"
      sampled_requests_enabled   = true
    }
  }

  visibility_config {
    cloudwatch_metrics_enabled = true
    metric_name                = "${local.name}-ingress"
    sampled_requests_enabled   = true
  }
}

resource "aws_cloudwatch_log_group" "waf" {
  # Name MUST start with aws-waf-logs-
  name              = "aws-waf-logs-${local.name}"
  retention_in_days = 365
  kms_key_id        = module.kms.key_arns["logs"]
}

resource "aws_wafv2_web_acl_logging_configuration" "ingress" {
  resource_arn            = aws_wafv2_web_acl.ingress.arn
  log_destination_configs = [aws_cloudwatch_log_group.waf.arn]

  redacted_fields {
    single_header {
      name = "authorization"
    }
  }
}

############################################
# Pod Identity roles for platform add-ons that need AWS APIs
############################################
data "aws_iam_policy_document" "pod_identity_assume" {
  statement {
    actions = ["sts:AssumeRole", "sts:TagSession"]
    principals {
      type        = "Service"
      identifiers = ["pods.eks.amazonaws.com"]
    }
  }
}

# --- AWS Load Balancer Controller (scoped subset of the upstream policy; refresh on upgrade) ---
resource "aws_iam_role" "lb_controller" {
  name               = "${local.name}-aws-lb-controller"
  assume_role_policy = data.aws_iam_policy_document.pod_identity_assume.json
}

resource "aws_iam_role_policy" "lb_controller" {
  name   = "aws-load-balancer-controller"
  role   = aws_iam_role.lb_controller.id
  policy = file("${path.module}/../../policies/aws-load-balancer-controller.json")
}

resource "aws_eks_pod_identity_association" "lb_controller" {
  cluster_name    = module.eks.cluster_name
  namespace       = "kube-system"
  service_account = "aws-load-balancer-controller"
  role_arn        = aws_iam_role.lb_controller.arn
}

# --- Velero (cluster backup to S3 + EBS snapshots) ---
resource "aws_iam_role" "velero" {
  name               = "${local.name}-velero"
  assume_role_policy = data.aws_iam_policy_document.pod_identity_assume.json
}

data "aws_iam_policy_document" "velero" {
  statement {
    actions = [
      "ec2:DescribeVolumes", "ec2:DescribeSnapshots", "ec2:CreateTags",
      "ec2:CreateVolume", "ec2:CreateSnapshot", "ec2:DeleteSnapshot",
    ]
    resources = ["*"]
    condition {
      test     = "StringEquals"
      variable = "aws:RequestedRegion"
      values   = [var.region]
    }
  }
  statement {
    actions   = ["s3:GetObject", "s3:DeleteObject", "s3:PutObject", "s3:AbortMultipartUpload", "s3:ListMultipartUploadParts"]
    resources = ["${module.s3.bucket_arns["velero"]}/*"]
  }
  statement {
    actions   = ["s3:ListBucket"]
    resources = [module.s3.bucket_arns["velero"]]
  }
  statement {
    actions   = ["kms:Decrypt", "kms:Encrypt", "kms:GenerateDataKey*", "kms:DescribeKey"]
    resources = [module.kms.key_arns["artifacts"]]
  }
}

resource "aws_iam_role_policy" "velero" {
  name   = "velero"
  role   = aws_iam_role.velero.id
  policy = data.aws_iam_policy_document.velero.json
}

resource "aws_eks_pod_identity_association" "velero" {
  cluster_name    = module.eks.cluster_name
  namespace       = "velero"
  service_account = "velero"
  role_arn        = aws_iam_role.velero.arn
}

# --- External Secrets controller: platform/* secrets only (tenants use their own IRSA store) ---
resource "aws_iam_role" "external_secrets" {
  name               = "${local.name}-external-secrets"
  assume_role_policy = data.aws_iam_policy_document.pod_identity_assume.json
}

data "aws_iam_policy_document" "external_secrets" {
  statement {
    actions   = ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"]
    resources = ["arn:aws:secretsmanager:${var.region}:${var.aws_account_id}:secret:platform/*"]
  }
}

resource "aws_iam_role_policy" "external_secrets" {
  name   = "external-secrets-platform"
  role   = aws_iam_role.external_secrets.id
  policy = data.aws_iam_policy_document.external_secrets.json
}

resource "aws_eks_pod_identity_association" "external_secrets" {
  cluster_name    = module.eks.cluster_name
  namespace       = "external-secrets"
  service_account = "external-secrets"
  role_arn        = aws_iam_role.external_secrets.arn
}

# --- Kyverno admission controller: reads signatures from ECR + the cosign public key ---
resource "aws_iam_role" "kyverno" {
  name               = "${local.name}-kyverno"
  assume_role_policy = data.aws_iam_policy_document.pod_identity_assume.json
}

data "aws_iam_policy_document" "kyverno" {
  # checkov:skip=CKV_AWS_356: ecr:GetAuthorizationToken does not support resource-level permissions
  statement {
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }
  statement {
    actions   = ["ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer", "ecr:DescribeImages"]
    resources = ["arn:aws:ecr:${var.region}:${var.aws_account_id}:repository/*"]
  }
  statement {
    actions   = ["kms:GetPublicKey", "kms:DescribeKey", "kms:Verify"]
    resources = [module.cicd.cosign_key_arn]
  }
}

resource "aws_iam_role_policy" "kyverno" {
  name   = "verify-image-signatures"
  role   = aws_iam_role.kyverno.id
  policy = data.aws_iam_policy_document.kyverno.json
}

resource "aws_eks_pod_identity_association" "kyverno" {
  cluster_name    = module.eks.cluster_name
  namespace       = "kyverno"
  service_account = "kyverno-admission-controller"
  role_arn        = aws_iam_role.kyverno.arn
}

############################################
# Bootstrap: Karpenter (must exist before tenant nodes) + ArgoCD (+ root app).
# After this, every in-cluster component is reconciled by ArgoCD from Git.
############################################
resource "helm_release" "karpenter" {
  count = var.bootstrap_cluster ? 1 : 0

  name             = "karpenter"
  namespace        = "kube-system"
  repository       = "oci://public.ecr.aws/karpenter"
  chart            = "karpenter"
  version          = "1.8.1"
  create_namespace = false
  wait             = true

  values = [yamlencode({
    settings = {
      clusterName       = module.eks.cluster_name
      interruptionQueue = module.eks.karpenter_interruption_queue
    }
    replicas    = 2
    tolerations = [{ key = "CriticalAddonsOnly", operator = "Exists" }]
    nodeSelector = {
      "platform.example.io/pool" = "core"
    }
    controller = {
      resources = {
        requests = { cpu = "500m", memory = "1Gi" }
        limits   = { memory = "1Gi" }
      }
    }
  })]

  # Nodes, CoreDNS and the admin access entry must exist first.
  depends_on = [module.eks]
}

resource "helm_release" "argocd" {
  count = var.bootstrap_cluster ? 1 : 0

  name             = "argocd"
  namespace        = "argocd"
  repository       = "https://argoproj.github.io/argo-helm"
  chart            = "argo-cd"
  version          = "9.1.0"
  create_namespace = true
  values           = [file("${path.module}/../../../k8s/values/argocd.yaml")]

  depends_on = [helm_release.karpenter]
}

resource "helm_release" "argocd_root" {
  count = var.bootstrap_cluster ? 1 : 0

  name       = "argocd-root"
  namespace  = "argocd"
  repository = "https://argoproj.github.io/argo-helm"
  chart      = "argocd-apps"
  version    = "2.0.2"

  values = [yamlencode({
    applications = {
      root = {
        namespace = "argocd"
        project   = "default"
        source = {
          repoURL        = var.platform_git_repo
          targetRevision = "main"
          path           = "2_infrastructure/k8s/platform"
          directory      = { recurse = true }
        }
        destination = { server = "https://kubernetes.default.svc", namespace = "argocd" }
        syncPolicy = {
          automated = { prune = true, selfHeal = true }
          # CRDs arrive with the add-on Applications, so custom resources may need a retry.
          syncOptions = ["SkipDryRunOnMissingResource=true"]
          retry       = { limit = 10, backoff = { duration = "30s", factor = 2, maxDuration = "5m" } }
        }
      }
    }
  })]

  depends_on = [helm_release.argocd]
}
