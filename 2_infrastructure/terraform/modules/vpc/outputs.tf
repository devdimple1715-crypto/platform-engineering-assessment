output "vpc_id" {
  description = "VPC ID."
  value       = aws_vpc.this.id
}

output "vpc_cidr" {
  description = "Primary VPC CIDR."
  value       = aws_vpc.this.cidr_block
}

output "pod_cidr" {
  description = "Secondary CIDR used for pod networking."
  value       = var.pod_cidr
}

output "public_subnet_ids" {
  description = "Public subnet IDs (internet-facing load balancers)."
  value       = [for az in var.azs : aws_subnet.public[az].id]
}

output "private_subnet_ids" {
  description = "Private subnet IDs (nodes, internal LBs)."
  value       = [for az in var.azs : aws_subnet.private[az].id]
}

output "pod_subnet_ids_by_az" {
  description = "Map AZ -> pod subnet ID, consumed by VPC CNI ENIConfig resources."
  value       = { for az, s in aws_subnet.pods : az => s.id }
}

output "intra_subnet_ids" {
  description = "Intra subnet IDs (EKS control-plane ENIs)."
  value       = [for az in var.azs : aws_subnet.intra[az].id]
}

output "database_subnet_ids" {
  description = "Database subnet IDs (RDS)."
  value       = [for az in var.azs : aws_subnet.database[az].id]
}

output "nat_public_ips" {
  description = "NAT gateway egress IPs (for partner allow-lists)."
  value       = [for e in aws_eip.nat : e.public_ip]
}

output "private_route_table_ids" {
  description = "Private route table IDs."
  value       = [for az in var.azs : aws_route_table.private[az].id]
}
