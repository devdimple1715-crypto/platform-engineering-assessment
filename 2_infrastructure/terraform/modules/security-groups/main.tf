############################################
# Security groups (L4 perimeter). Pod-to-pod tenant isolation is done in-cluster
# with NetworkPolicy; SGs only express the coarse tiers:
#   internet -> ALB(443) -> pods/nodes -> RDS(5432)
#   admin CIDRs -> EKS private API(443)
############################################

resource "aws_security_group" "alb" {
  name_prefix = "${var.name}-alb-"
  description = "Public ALB (behind AWS WAF): HTTPS in, targets in pod/node CIDRs out"
  vpc_id      = var.vpc_id
  tags        = merge(var.tags, { Name = "${var.name}-alb" })

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_security_group" "nodes" {
  name_prefix = "${var.name}-nodes-"
  description = "EKS worker nodes and pod ENIs (custom networking)"
  vpc_id      = var.vpc_id
  tags = merge(var.tags, {
    Name                     = "${var.name}-nodes"
    "karpenter.sh/discovery" = var.cluster_name
  })

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_security_group" "cluster" {
  name_prefix = "${var.name}-cluster-"
  description = "Additional SG for the EKS control-plane ENIs (private endpoint access)"
  vpc_id      = var.vpc_id
  tags        = merge(var.tags, { Name = "${var.name}-cluster" })

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_security_group" "rds" {
  name_prefix = "${var.name}-rds-"
  description = "RDS PostgreSQL: 5432 from EKS nodes/pods only"
  vpc_id      = var.vpc_id
  tags        = merge(var.tags, { Name = "${var.name}-rds" })

  lifecycle {
    create_before_destroy = true
  }
}

# ---------------- ALB ----------------
resource "aws_vpc_security_group_ingress_rule" "alb_https" {
  security_group_id = aws_security_group.alb.id
  description       = "HTTPS from internet (filtered by AWS WAF)"
  cidr_ipv4         = "0.0.0.0/0"
  from_port         = 443
  to_port           = 443
  ip_protocol       = "tcp"
}

resource "aws_vpc_security_group_egress_rule" "alb_to_targets" {
  for_each = toset([var.vpc_cidr, var.pod_cidr])

  security_group_id = aws_security_group.alb.id
  description       = "To IP-mode targets in ${each.value}"
  cidr_ipv4         = each.value
  from_port         = 1024
  to_port           = 65535
  ip_protocol       = "tcp"
}

# ---------------- Nodes ----------------
resource "aws_vpc_security_group_ingress_rule" "nodes_self" {
  security_group_id            = aws_security_group.nodes.id
  description                  = "Node/pod to node/pod (NetworkPolicy enforces tenant isolation)"
  referenced_security_group_id = aws_security_group.nodes.id
  ip_protocol                  = "-1"
}

resource "aws_vpc_security_group_ingress_rule" "nodes_from_cluster" {
  for_each = { kubelet = 10250, webhooks = 443, webhooks_alt = 9443 }

  security_group_id            = aws_security_group.nodes.id
  description                  = "Control plane -> ${each.key}"
  referenced_security_group_id = aws_security_group.cluster.id
  from_port                    = each.value
  to_port                      = each.value
  ip_protocol                  = "tcp"
}

resource "aws_vpc_security_group_ingress_rule" "nodes_from_alb" {
  # checkov:skip=CKV_AWS_25: source is the ALB security group, not 0.0.0.0/0
  security_group_id            = aws_security_group.nodes.id
  description                  = "ALB to pod/node targets"
  referenced_security_group_id = aws_security_group.alb.id
  from_port                    = 1024
  to_port                      = 65535
  ip_protocol                  = "tcp"
}

# Nodes need egress for image pulls not covered by VPC endpoints (public registries)
# and tenant egress; fine-grained egress is controlled per-namespace via NetworkPolicy.
resource "aws_vpc_security_group_egress_rule" "nodes_all" {
  security_group_id = aws_security_group.nodes.id
  description       = "Egress via NAT / VPC endpoints; narrowed per tenant by NetworkPolicy"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}

# ---------------- Control plane ----------------
resource "aws_vpc_security_group_ingress_rule" "cluster_from_nodes" {
  security_group_id            = aws_security_group.cluster.id
  description                  = "Nodes/pods to API server"
  referenced_security_group_id = aws_security_group.nodes.id
  from_port                    = 443
  to_port                      = 443
  ip_protocol                  = "tcp"
}

resource "aws_vpc_security_group_ingress_rule" "cluster_from_admin" {
  for_each = toset(var.admin_cidrs)

  security_group_id = aws_security_group.cluster.id
  description       = "Admin/CI network ${each.value} to private API endpoint"
  cidr_ipv4         = each.value
  from_port         = 443
  to_port           = 443
  ip_protocol       = "tcp"
}

resource "aws_vpc_security_group_egress_rule" "cluster_to_nodes" {
  security_group_id            = aws_security_group.cluster.id
  description                  = "API server to kubelet/webhooks"
  referenced_security_group_id = aws_security_group.nodes.id
  ip_protocol                  = "-1"
}

# ---------------- RDS ----------------
resource "aws_vpc_security_group_ingress_rule" "rds_from_nodes" {
  security_group_id            = aws_security_group.rds.id
  description                  = "PostgreSQL from EKS nodes / pod ENIs"
  referenced_security_group_id = aws_security_group.nodes.id
  from_port                    = 5432
  to_port                      = 5432
  ip_protocol                  = "tcp"
}
# No egress rules on RDS SG: stateful replies are allowed implicitly.
