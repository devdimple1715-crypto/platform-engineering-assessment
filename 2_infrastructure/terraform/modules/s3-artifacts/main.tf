############################################
# Buckets:
#   artifacts    CI build artifacts, SBOMs, test reports (tenants/<name>/...)
#   tenant-data  application object storage, prefix-per-tenant, per-tenant KMS key
#   velero       cluster backups (k8s objects + EBS snapshot metadata)
#   access-logs  server access logs for all of the above
# All: versioned, SSE-KMS (bucket key), public access blocked, TLS-only, owner-enforced.
############################################

data "aws_caller_identity" "current" {}

locals {
  data_bucket = toset(["artifacts", "tenant-data", "velero"])
  all_buckets = setunion(local.data_bucket, ["access-logs"])
}

resource "aws_s3_bucket" "this" {
  # checkov:skip=CKV_AWS_18: access-logs bucket cannot log to itself; others log to it
  # checkov:skip=CKV_AWS_144: access-logs bucket is intentionally not replicated; data buckets are (replication.tf)
  # checkov:skip=CKV2_AWS_62: no event-driven consumers; not required
  for_each = local.all_buckets

  bucket        = "${var.name}-${each.key}"
  force_destroy = false
  tags          = merge(var.tags, { Purpose = each.key })
}

resource "aws_s3_bucket_public_access_block" "this" {
  for_each = aws_s3_bucket.this

  bucket                  = each.value.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "this" {
  for_each = aws_s3_bucket.this

  bucket = each.value.id
  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_versioning" "this" {
  for_each = aws_s3_bucket.this

  bucket = each.value.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "this" {
  for_each = aws_s3_bucket.this

  bucket = each.value.id
  rule {
    # S3 server access logging does not support SSE-KMS destinations -> SSE-S3 for that bucket only.
    apply_server_side_encryption_by_default {
      sse_algorithm     = each.key == "access-logs" ? "AES256" : "aws:kms"
      kms_master_key_id = each.key == "access-logs" ? null : var.kms_key_arn
    }
    bucket_key_enabled = each.key != "access-logs"
  }
}

resource "aws_s3_bucket_logging" "this" {
  for_each = local.data_bucket

  bucket        = aws_s3_bucket.this[each.key].id
  target_bucket = aws_s3_bucket.this["access-logs"].id
  target_prefix = "${each.key}/"
}

resource "aws_s3_bucket_lifecycle_configuration" "this" {
  for_each = aws_s3_bucket.this

  bucket = each.value.id

  rule {
    id     = "abort-incomplete-mpu"
    status = "Enabled"
    filter {}
    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }

  rule {
    id     = "noncurrent-versions"
    status = "Enabled"
    filter {}
    noncurrent_version_transition {
      noncurrent_days = 30
      storage_class   = "STANDARD_IA"
    }
    noncurrent_version_expiration {
      noncurrent_days = var.noncurrent_version_expiry_days
    }
  }

  rule {
    id     = "tiering"
    status = "Enabled"
    filter {}
    transition {
      days          = 30
      storage_class = each.key == "tenant-data" ? "INTELLIGENT_TIERING" : "STANDARD_IA"
    }
    dynamic "expiration" {
      for_each = each.key == "artifacts" ? [var.artifact_expiry_days] : (each.key == "access-logs" ? [var.log_retention_days] : [])
      content {
        days = expiration.value
      }
    }
  }
}

############################################
# Bucket policies
############################################
data "aws_iam_policy_document" "bucket" {
  for_each = aws_s3_bucket.this

  statement {
    sid       = "DenyInsecureTransport"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [each.value.arn, "${each.value.arn}/*"]
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }

  dynamic "statement" {
    for_each = each.key == "access-logs" ? [1] : []
    content {
      sid       = "S3ServerAccessLogs"
      actions   = ["s3:PutObject"]
      resources = ["${each.value.arn}/*"]
      principals {
        type        = "Service"
        identifiers = ["logging.s3.amazonaws.com"]
      }
      condition {
        test     = "StringEquals"
        variable = "aws:SourceAccount"
        values   = [data.aws_caller_identity.current.account_id]
      }
    }
  }

  # tenant-data: objects under tenants/<name>/ MUST be encrypted with that tenant's key,
  # so even a mis-scoped IAM policy cannot write cleartext-to-another-key data.
  dynamic "statement" {
    for_each = each.key == "tenant-data" ? var.tenant_kms_keys : {}
    content {
      sid       = "EnforceTenantKey${replace(title(statement.key), "-", "")}"
      effect    = "Deny"
      actions   = ["s3:PutObject"]
      resources = ["${each.value.arn}/tenants/${statement.key}/*"]
      principals {
        type        = "*"
        identifiers = ["*"]
      }
      condition {
        test     = "StringNotEquals"
        variable = "s3:x-amz-server-side-encryption-aws-kms-key-id"
        values   = [statement.value]
      }
    }
  }
}

resource "aws_s3_bucket_policy" "this" {
  for_each = aws_s3_bucket.this

  bucket = each.value.id
  policy = data.aws_iam_policy_document.bucket[each.key].json

  depends_on = [aws_s3_bucket_public_access_block.this]
}
