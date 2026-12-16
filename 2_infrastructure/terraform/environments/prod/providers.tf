provider "aws" {
  region              = var.region
  allowed_account_ids = [var.aws_account_id] # refuses to run against the wrong account

  default_tags {
    tags = local.base_tags
  }
}

# DR region: S3 CRR replicas, RDS backup replication.
provider "aws" {
  alias               = "dr"
  region              = var.dr_region
  allowed_account_ids = [var.aws_account_id]

  default_tags {
    tags = local.base_tags
  }
}

# Used only for the one-time bootstrap (Karpenter + ArgoCD); everything after that is GitOps.
# Private API endpoint => run from an in-VPC runner / VPN.
provider "helm" {
  kubernetes = {
    host                   = module.eks.cluster_endpoint
    cluster_ca_certificate = base64decode(module.eks.cluster_certificate_authority_data)
    exec = {
      api_version = "client.authentication.k8s.io/v1beta1"
      command     = "aws"
      args        = ["eks", "get-token", "--cluster-name", module.eks.cluster_name, "--region", var.region]
    }
  }
}
