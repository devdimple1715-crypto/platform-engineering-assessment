############################################
# IAM guardrails for multi-tenancy.
#  1. Tenant permissions boundary: the MAXIMUM any tenant workload/CI role can ever do,
#     regardless of what its identity policy says (defence against policy mistakes).
#     ABAC: a principal tagged tenant=X cannot touch resources tagged tenant=Y.
#  2. Break-glass admin role: MFA-only, short session, audited (CloudTrail alert on use).
# Human SSO access (Identity Center permission sets) is managed in the org/identity repo;
# this module only consumes the resulting role ARNs.
############################################

data "aws_partition" "current" {}
data "aws_caller_identity" "current" {}

locals {
  partition  = data.aws_partition.current.partition
  account_id = data.aws_caller_identity.current.account_id
}

data "aws_iam_policy_document" "tenant_boundary" {
  statement {
    sid    = "AllowedServices"
    effect = "Allow"
    actions = [
      "s3:*", "secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret",
      "secretsmanager:ListSecretVersionIds",
      "kms:Decrypt", "kms:Encrypt", "kms:GenerateDataKey*", "kms:DescribeKey", "kms:Sign", "kms:GetPublicKey",
      "sqs:*", "sns:Publish", "dynamodb:*", "ecr:*", "logs:CreateLogStream", "logs:PutLogEvents",
      "cloudwatch:PutMetricData", "xray:PutTraceSegments", "sts:GetCallerIdentity",
      "rds-db:connect",
    ]
    resources = ["*"]
    condition {
      test     = "StringEquals"
      variable = "aws:RequestedRegion"
      values   = var.allowed_regions
    }
  }

  statement {
    sid    = "AllowGlobalEcrAuth"
    effect = "Allow"
    actions = [
      "ecr:GetAuthorizationToken",
    ]
    resources = ["*"]
  }

  statement {
    sid    = "DenyCrossTenantByTag"
    effect = "Deny"
    actions = [
      "s3:*", "secretsmanager:*", "kms:*", "sqs:*", "sns:*", "dynamodb:*", "ecr:*",
    ]
    resources = ["*"]
    condition {
      test     = "StringNotEqualsIfExists"
      variable = "aws:ResourceTag/tenant"
      values   = ["$${aws:PrincipalTag/tenant}"]
    }
    # Only applies when the resource actually carries a tenant tag.
    condition {
      test     = "Null"
      variable = "aws:ResourceTag/tenant"
      values   = ["false"]
    }
  }

  statement {
    sid    = "DenyPrivilegeEscalationAndDestruction"
    effect = "Deny"
    actions = [
      "iam:*", "organizations:*", "account:*",
      "kms:ScheduleKeyDeletion", "kms:PutKeyPolicy", "kms:DisableKey", "kms:CreateGrant",
      "s3:PutBucketPolicy", "s3:DeleteBucketPolicy", "s3:PutBucketPublicAccessBlock",
      "s3:PutEncryptionConfiguration", "s3:DeleteBucket", "s3:PutBucketVersioning",
      "s3:PutReplicationConfiguration", "s3:PutLifecycleConfiguration",
      "ecr:DeleteRepository", "ecr:SetRepositoryPolicy", "ecr:PutLifecyclePolicy",
      "cloudtrail:*", "config:*", "guardduty:*",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_policy" "tenant_boundary" {
  name        = "${var.name}-tenant-boundary"
  description = "Permissions boundary for every tenant workload and CI role"
  policy      = data.aws_iam_policy_document.tenant_boundary.json
  tags        = var.tags
}

############################################
# Break-glass
############################################
data "aws_iam_policy_document" "break_glass_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "AWS"
      identifiers = length(var.break_glass_principal_arns) > 0 ? var.break_glass_principal_arns : ["arn:${local.partition}:iam::${local.account_id}:root"]
    }
    condition {
      test     = "Bool"
      variable = "aws:MultiFactorAuthPresent"
      values   = ["true"]
    }
    condition {
      test     = "NumericLessThan"
      variable = "aws:MultiFactorAuthAge"
      values   = ["900"]
    }
  }
}

resource "aws_iam_role" "break_glass" {
  name                 = "${var.name}-break-glass"
  assume_role_policy   = data.aws_iam_policy_document.break_glass_assume.json
  max_session_duration = 3600
  tags                 = merge(var.tags, { alerting = "page-on-assume" })
}

resource "aws_iam_role_policy_attachment" "break_glass" {
  role       = aws_iam_role.break_glass.name
  policy_arn = "arn:${local.partition}:iam::aws:policy/AdministratorAccess"
}

# Page the platform on-call whenever break-glass is assumed.
resource "aws_cloudwatch_event_rule" "break_glass_used" {
  name        = "${var.name}-break-glass-used"
  description = "Break-glass role assumed"
  event_pattern = jsonencode({
    source        = ["aws.sts"]
    "detail-type" = ["AWS API Call via CloudTrail"]
    detail = {
      eventName         = ["AssumeRole"]
      requestParameters = { roleArn = [aws_iam_role.break_glass.arn] }
    }
  })
  tags = var.tags
}

data "aws_iam_policy_document" "security_alerts_key" {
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

  # EventBridge cannot publish to a topic encrypted with the AWS-managed SNS key.
  statement {
    sid       = "EventBridgePublish"
    actions   = ["kms:Decrypt", "kms:GenerateDataKey*"]
    resources = ["*"]
    principals {
      type        = "Service"
      identifiers = ["events.amazonaws.com"]
    }
  }
}

resource "aws_kms_key" "security_alerts" {
  description             = "${var.name} security alert topic"
  enable_key_rotation     = true
  deletion_window_in_days = 30
  policy                  = data.aws_iam_policy_document.security_alerts_key.json
  tags                    = var.tags
}

resource "aws_sns_topic" "security_alerts" {
  name              = "${var.name}-security-alerts"
  kms_master_key_id = aws_kms_key.security_alerts.arn
  tags              = var.tags
}

data "aws_iam_policy_document" "security_alerts_topic" {
  statement {
    sid       = "EventBridgePublish"
    actions   = ["sns:Publish"]
    resources = [aws_sns_topic.security_alerts.arn]
    principals {
      type        = "Service"
      identifiers = ["events.amazonaws.com"]
    }
    condition {
      test     = "ArnEquals"
      variable = "aws:SourceArn"
      values   = [aws_cloudwatch_event_rule.break_glass_used.arn]
    }
  }
}

resource "aws_sns_topic_policy" "security_alerts" {
  arn    = aws_sns_topic.security_alerts.arn
  policy = data.aws_iam_policy_document.security_alerts_topic.json
}

resource "aws_cloudwatch_event_target" "break_glass_used" {
  rule      = aws_cloudwatch_event_rule.break_glass_used.name
  target_id = "SecurityAlerts"
  arn       = aws_sns_topic.security_alerts.arn
}

resource "aws_sns_topic_subscription" "security_alerts" {
  for_each = toset(var.security_alert_emails)

  topic_arn = aws_sns_topic.security_alerts.arn
  protocol  = "email"
  endpoint  = each.value
}
