############################################
# EKS managed add-ons. Versions resolve to the latest compatible build for the
# cluster version at plan time (pin explicitly in prod via a tfvars override if
# you need change-controlled upgrades).
############################################

locals {
  # VPC CNI:
  #  - prefix delegation: 16 IPs per ENI slot -> far higher pod density per node
  #  - custom networking: pods take IPs from the 100.64/16 secondary CIDR (ENIConfig per AZ)
  #  - network policy agent: enforces Kubernetes NetworkPolicy (default-deny per tenant)
  vpc_cni_config = jsonencode({
    env = {
      ENABLE_PREFIX_DELEGATION           = "true"
      WARM_PREFIX_TARGET                 = "1"
      AWS_VPC_K8S_CNI_CUSTOM_NETWORK_CFG = "true"
      ENI_CONFIG_LABEL_DEF               = "topology.kubernetes.io/zone"
    }
    # ENIConfigs must exist before the first node: without them no pod gets an IP, so
    # ArgoCD could never start to deliver them from Git.
    eniConfig = {
      create = true
      region = local.region
      subnets = {
        for az, subnet_id in var.pod_subnet_ids_by_az : az => {
          id             = subnet_id
          securityGroups = [var.node_security_group_id]
        }
      }
    }
    enableNetworkPolicy = "true"
    nodeAgent = {
      enablePolicyEventLogs = "true"
    }
  })

  addons = {
    "vpc-cni"                = { config = local.vpc_cni_config, before_compute = true }
    "eks-pod-identity-agent" = { config = null, before_compute = true }
    "kube-proxy"             = { config = null, before_compute = false }
    "coredns" = {
      config = jsonencode({
        tolerations  = [{ key = "CriticalAddonsOnly", operator = "Exists" }]
        replicaCount = 3
      })
      before_compute = false
    }
    "aws-ebs-csi-driver" = { config = null, before_compute = false }
  }

  addon_pod_identities = {
    "vpc-cni"            = { namespace = "kube-system", sa = "aws-node", policy = "AmazonEKS_CNI_Policy" }
    "aws-ebs-csi-driver" = { namespace = "kube-system", sa = "ebs-csi-controller-sa", policy = "service-role/AmazonEBSCSIDriverPolicy" }
  }
}

data "aws_eks_addon_version" "this" {
  for_each = local.addons

  addon_name         = each.key
  kubernetes_version = aws_eks_cluster.this.version
  most_recent        = true
}

data "aws_iam_policy_document" "pod_identity_assume" {
  statement {
    actions = ["sts:AssumeRole", "sts:TagSession"]
    principals {
      type        = "Service"
      identifiers = ["pods.eks.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "addon" {
  for_each = local.addon_pod_identities

  name_prefix        = "${var.cluster_name}-${substr(each.key, 0, 12)}-"
  assume_role_policy = data.aws_iam_policy_document.pod_identity_assume.json
  tags               = var.tags
}

resource "aws_iam_role_policy_attachment" "addon" {
  for_each = local.addon_pod_identities

  role       = aws_iam_role.addon[each.key].name
  policy_arn = "arn:${local.partition}:iam::aws:policy/${each.value.policy}"
}

resource "aws_eks_addon" "before_compute" {
  for_each = { for k, v in local.addons : k => v if v.before_compute }

  cluster_name                = aws_eks_cluster.this.name
  addon_name                  = each.key
  addon_version               = data.aws_eks_addon_version.this[each.key].version
  configuration_values        = each.value.config
  resolve_conflicts_on_create = "OVERWRITE"
  resolve_conflicts_on_update = "PRESERVE"

  dynamic "pod_identity_association" {
    for_each = contains(keys(local.addon_pod_identities), each.key) ? [local.addon_pod_identities[each.key]] : []
    content {
      role_arn        = aws_iam_role.addon[each.key].arn
      service_account = pod_identity_association.value.sa
    }
  }

  tags = var.tags
}

resource "aws_eks_addon" "this" {
  for_each = { for k, v in local.addons : k => v if !v.before_compute }

  cluster_name                = aws_eks_cluster.this.name
  addon_name                  = each.key
  addon_version               = data.aws_eks_addon_version.this[each.key].version
  configuration_values        = each.value.config
  resolve_conflicts_on_create = "OVERWRITE"
  resolve_conflicts_on_update = "PRESERVE"

  dynamic "pod_identity_association" {
    for_each = contains(keys(local.addon_pod_identities), each.key) ? [local.addon_pod_identities[each.key]] : []
    content {
      role_arn        = aws_iam_role.addon[each.key].arn
      service_account = pod_identity_association.value.sa
    }
  }

  tags = var.tags

  depends_on = [aws_eks_node_group.core]
}
