locals {
  name         = "platform-${var.environment}"
  cluster_name = local.name

  base_tags = {
    platform      = "multi-tenant"
    environment   = var.environment
    "managed-by"  = "terraform"
    "cost-center" = "CC-0001-platform"
    repo          = "example-org/platform"
  }

  # Single source of truth: one YAML per tenant, also read by the ArgoCD ApplicationSet.
  tenants = {
    for f in fileset(var.tenants_dir, "*.yaml") :
    trimsuffix(f, ".yaml") => yamldecode(file("${var.tenants_dir}/${f}"))
  }
}

module "kms" {
  source = "../../modules/kms"

  name = local.name
}

module "vpc" {
  source = "../../modules/vpc"

  name               = local.name
  cluster_name       = local.cluster_name
  vpc_cidr           = var.vpc_cidr
  pod_cidr           = var.pod_cidr
  azs                = ["${var.region}a", "${var.region}b", "${var.region}c"]
  single_nat_gateway = var.single_nat_gateway
  kms_key_arn        = module.kms.key_arns["logs"]
}

module "security_groups" {
  source = "../../modules/security-groups"

  name         = local.name
  cluster_name = local.cluster_name
  vpc_id       = module.vpc.vpc_id
  vpc_cidr     = module.vpc.vpc_cidr
  pod_cidr     = module.vpc.pod_cidr
  admin_cidrs  = var.admin_cidrs
}

module "eks" {
  source = "../../modules/eks"

  cluster_name                 = local.cluster_name
  kubernetes_version           = var.kubernetes_version
  control_plane_subnet_ids     = module.vpc.intra_subnet_ids
  node_subnet_ids              = module.vpc.private_subnet_ids
  pod_subnet_ids_by_az         = module.vpc.pod_subnet_ids_by_az
  cluster_security_group_id    = module.security_groups.cluster_sg_id
  node_security_group_id       = module.security_groups.node_sg_id
  endpoint_public_access       = var.endpoint_public_access
  endpoint_public_access_cidrs = var.endpoint_public_access_cidrs
  kms_key_arn                  = module.kms.key_arns["eks"]
  logs_kms_key_arn             = module.kms.key_arns["logs"]
  core_node_instance_types     = var.core_node_instance_types
  core_node_scaling            = var.core_node_scaling
  platform_admin_role_arns     = var.platform_admin_role_arns
  platform_viewer_role_arns    = var.platform_viewer_role_arns
}

module "iam_rbac" {
  source = "../../modules/iam-rbac"

  name                       = local.name
  allowed_regions            = [var.region, var.dr_region]
  break_glass_principal_arns = var.break_glass_principal_arns
  security_alert_emails      = var.security_alert_emails
}

module "s3" {
  source = "../../modules/s3-artifacts"
  providers = {
    aws    = aws
    aws.dr = aws.dr
  }

  name               = "${var.org_prefix}-${local.name}"
  kms_key_arn        = module.kms.key_arns["artifacts"]
  tenant_kms_keys    = { for k, t in module.tenant : k => t.kms_key_arn }
  enable_replication = var.enable_dr_replication
}

module "rds" {
  source = "../../modules/rds"
  providers = {
    aws    = aws
    aws.dr = aws.dr
  }

  name                        = local.name
  subnet_ids                  = module.vpc.database_subnet_ids
  security_group_ids          = [module.security_groups.rds_sg_id]
  instance_class              = var.rds_instance_class
  multi_az                    = var.rds_multi_az
  backup_retention_days       = var.rds_backup_retention_days
  deletion_protection         = var.environment == "prod"
  kms_key_arn                 = module.kms.key_arns["rds"]
  enable_cross_region_backups = var.enable_dr_replication
  dr_kms_key_arn              = module.s3.dr_kms_key_arn
}

module "tenant" {
  source   = "../../modules/tenant-namespace"
  for_each = local.tenants

  tenant = {
    name        = each.value.name
    costCenter  = each.value.costCenter
    tier        = try(each.value.tier, "standard")
    compliance  = try(each.value.compliance, "none")
    owners      = each.value.owners
    database    = try(each.value.database, { enabled = false })
    viewerRoles = try(each.value.viewerRoles, [])
  }

  platform_name            = local.name
  cluster_name             = module.eks.cluster_name
  cluster_oidc_issuer_url  = module.eks.oidc_issuer_url
  oidc_provider_arn        = module.eks.oidc_provider_arn
  permissions_boundary_arn = module.iam_rbac.tenant_permissions_boundary_arn
  tenant_data_bucket_arn   = module.s3.bucket_arns["tenant-data"]
  rds_endpoint             = module.rds.endpoint
}

module "cicd" {
  source = "../../modules/cicd"

  name = local.name
  tenants = {
    for k, t in local.tenants : k => {
      costCenter         = t.costCenter
      ecrRepositories    = try(t.ecrRepositories, [])
      githubRepositories = try(t.github.repositories, [])
    }
  }
  artifact_bucket_arn      = module.s3.bucket_arns["artifacts"]
  ecr_kms_key_arn          = module.kms.key_arns["artifacts"]
  permissions_boundary_arn = module.iam_rbac.tenant_permissions_boundary_arn
}
