############################################
# Cross-Region Replication -> eu-west-1 (DR). Replica buckets get their own KMS key
# in the DR region. Replica storage class STANDARD_IA (rarely read).
############################################

resource "aws_kms_key" "dr" {
  count    = var.enable_replication ? 1 : 0
  provider = aws.dr

  description             = "${var.name} DR replica encryption"
  enable_key_rotation     = true
  deletion_window_in_days = 30
  policy                  = data.aws_iam_policy_document.dr_key.json
  tags                    = var.tags
}

data "aws_iam_policy_document" "dr_key" {
  # checkov:skip=CKV_AWS_109: key policy - Resource "*" means this key only
  # checkov:skip=CKV_AWS_111: key policy - Resource "*" means this key only
  # checkov:skip=CKV_AWS_356: key policy - Resource "*" means this key only
  statement {
    sid       = "AccountAdmin"
    actions   = ["kms:*"]
    resources = ["*"]
    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${data.aws_caller_identity.current.account_id}:root"]
    }
  }
}

resource "aws_s3_bucket" "replica" {
  # Versioning, PAB, SSE-KMS and lifecycle are separate resources below (checkov cannot link for_each siblings).
  # checkov:skip=CKV_AWS_21: versioning enabled in aws_s3_bucket_versioning.replica
  # checkov:skip=CKV2_AWS_6: public access block in aws_s3_bucket_public_access_block.replica
  # checkov:skip=CKV_AWS_145: SSE-KMS in aws_s3_bucket_server_side_encryption_configuration.replica
  # checkov:skip=CKV_AWS_144: this IS the replication destination
  # checkov:skip=CKV_AWS_18: DR replicas; source buckets carry access logging
  # checkov:skip=CKV2_AWS_61: lifecycle in aws_s3_bucket_lifecycle_configuration.replica
  # checkov:skip=CKV2_AWS_62: no event-driven consumers; not required
  for_each = var.enable_replication ? local.data_bucket : toset([])
  provider = aws.dr

  bucket = "${var.name}-${each.key}-dr"
  tags   = merge(var.tags, { Purpose = "${each.key}-replica" })
}

resource "aws_s3_bucket_public_access_block" "replica" {
  for_each = aws_s3_bucket.replica
  provider = aws.dr

  bucket                  = each.value.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "replica" {
  for_each = aws_s3_bucket.replica
  provider = aws.dr

  bucket = each.value.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "replica" {
  for_each = aws_s3_bucket.replica
  provider = aws.dr

  bucket = each.value.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = "aws:kms"
      kms_master_key_id = aws_kms_key.dr[0].arn
    }
    bucket_key_enabled = true
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "replica" {
  for_each = aws_s3_bucket.replica
  provider = aws.dr

  bucket = each.value.id

  rule {
    id     = "abort-mpu-and-expire-noncurrent"
    status = "Enabled"
    filter {}
    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
    noncurrent_version_expiration {
      noncurrent_days = var.noncurrent_version_expiry_days
    }
  }
}

data "aws_iam_policy_document" "replication_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["s3.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "replication" {
  count = var.enable_replication ? 1 : 0

  name_prefix        = "${substr(var.name, 0, 24)}-s3crr-"
  assume_role_policy = data.aws_iam_policy_document.replication_assume.json
  tags               = var.tags
}

data "aws_iam_policy_document" "replication" {
  count = var.enable_replication ? 1 : 0

  statement {
    actions   = ["s3:GetReplicationConfiguration", "s3:ListBucket"]
    resources = [for k in local.data_bucket : aws_s3_bucket.this[k].arn]
  }
  statement {
    actions   = ["s3:GetObjectVersionForReplication", "s3:GetObjectVersionAcl", "s3:GetObjectVersionTagging"]
    resources = [for k in local.data_bucket : "${aws_s3_bucket.this[k].arn}/*"]
  }
  statement {
    actions   = ["s3:ReplicateObject", "s3:ReplicateDelete", "s3:ReplicateTags"]
    resources = [for b in aws_s3_bucket.replica : "${b.arn}/*"]
  }
  statement {
    actions   = ["kms:Decrypt"]
    resources = concat([var.kms_key_arn], values(var.tenant_kms_keys))
  }
  statement {
    actions   = ["kms:Encrypt", "kms:GenerateDataKey"]
    resources = [aws_kms_key.dr[0].arn]
  }
}

resource "aws_iam_role_policy" "replication" {
  count = var.enable_replication ? 1 : 0

  name   = "s3-crr"
  role   = aws_iam_role.replication[0].id
  policy = data.aws_iam_policy_document.replication[0].json
}

resource "aws_s3_bucket_replication_configuration" "this" {
  for_each = var.enable_replication ? local.data_bucket : toset([])

  bucket = aws_s3_bucket.this[each.key].id
  role   = aws_iam_role.replication[0].arn

  rule {
    id     = "dr"
    status = "Enabled"
    filter {}

    delete_marker_replication {
      status = "Enabled"
    }

    source_selection_criteria {
      sse_kms_encrypted_objects {
        status = "Enabled"
      }
    }

    destination {
      bucket        = aws_s3_bucket.replica[each.key].arn
      storage_class = "STANDARD_IA"
      encryption_configuration {
        replica_kms_key_id = aws_kms_key.dr[0].arn
      }
      metrics {
        status = "Enabled"
        event_threshold {
          minutes = 15
        }
      }
      replication_time {
        status = "Enabled"
        time {
          minutes = 15
        }
      }
    }
  }

  depends_on = [aws_s3_bucket_versioning.this, aws_s3_bucket_versioning.replica]
}
