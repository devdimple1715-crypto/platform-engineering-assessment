# Terraform — Setup & Deployment

## Layout

```
terraform/
├── modules/
│   ├── kms/               platform CMKs (eks, logs, rds, artifacts, backup), rotation on
│   ├── vpc/               3-AZ VPC, 100.64/16 pod CIDR, NAT per AZ, 14 VPC endpoints, flow logs
│   ├── security-groups/   ALB / nodes / control plane / RDS tiers
│   ├── eks/               EKS (private, API auth, KMS), core MNG, add-ons + Pod Identity,
│   │                      access entries, OIDC provider, Karpenter IAM + interruption queue
│   ├── iam-rbac/          tenant permissions boundary (ABAC), MFA break-glass + alert
│   ├── tenant-namespace/  per tenant: KMS key, workload role, ESO role, access entry, DB secret
│   ├── cicd/              GitHub OIDC, per-tenant ECR (+lifecycle, scanning), CI roles, cosign key
│   ├── rds/               PostgreSQL Multi-AZ, hardened params, PITR, cross-region backups
│   └── s3-artifacts/      artifacts / tenant-data / velero / access-logs buckets + CRR
├── environments/
│   ├── prod/              composition root (one AWS account), WAF, add-on roles, bootstrap
│   └── dev/               same composition, cost-reduced tfvars
└── policies/              JSON IAM policies (AWS Load Balancer Controller)
```

Tenants are **not** declared in Terraform code. Each environment reads [`../tenants/*.yaml`](../tenants), the same files ArgoCD uses. Onboarding a team is one PR.

## Prerequisites

| Tool | Version |
|------|---------|
| Terraform | ≥ 1.11 (write-only arguments, ephemeral resources, S3 native locking) |
| AWS CLI v2 | for `eks get-token` (Helm bootstrap) |
| tflint / checkov / kubeconform / helm | for `make lint` |
| Access | SSO admin role in the target account; network path to the private EKS endpoint (VPN or in-VPC runner) for the bootstrap step |

One-time, per account: an encrypted, versioned **state bucket** (`backend.hcl.example`). IAM Identity Center permission sets per team must already exist.

## Deploy (per environment)

```bash
cd 2_infrastructure/terraform/environments/prod
cp backend.hcl.example backend.hcl            # fill in state bucket
cp terraform.tfvars.example terraform.tfvars  # fill in account id, SSO role ARNs, CIDRs

terraform init -backend-config=backend.hcl
terraform plan -out=tfplan                    # review! (CI posts this on the PR)
terraform apply tfplan
```

First-apply ordering is handled by dependencies. In practice, for a brand-new account, apply in two phases so the Helm bootstrap only runs once the cluster is reachable:

```bash
terraform apply -var bootstrap_cluster=false    # network, EKS, IAM, data, tenants (~25 min)
terraform apply                                 # Karpenter + ArgoCD + root app (~5 min)
```

After bootstrap:

1. `aws eks update-kubeconfig --name platform-prod --region eu-central-1`
2. Check the environment-specific names in `k8s/platform/` (cluster name, node role, Velero bucket) match the Terraform outputs. ENIConfigs are created by the VPC CNI add-on.
3. ArgoCD syncs everything else: Kyverno, ESO, Velero, the AWS Load Balancer Controller, metrics-server, the OTel collectors and all tenants.

## Onboard a tenant

1. Add `2_infrastructure/tenants/<team>.yaml` (copy `payments.yaml`). It is validated against `k8s/charts/tenant/values.schema.json`.
2. Open a PR. CI runs `make ci` (schema, render, kubeconform, checkov, `terraform plan`).
3. Merge. `terraform apply` creates the AWS side; ArgoCD creates the Kubernetes side; the New Relic Terraform creates SLOs and alerts.

## Validation (no AWS credentials needed)

```bash
make fmt-check validate tflint checkov kubeconform otel-validate
```

`terraform validate` runs with `-backend=false`. **No `plan` or `apply` was run while building this repository** (no AWS account was used). Modules with an aliased DR provider (`rds`, `s3-artifacts`) are validated through the environment roots.

## Conventions

- Provider pinning: `aws ~> 6.20`, `helm ~> 3.0`, `random ~> 3.7` in roots; ranges in modules. Lock files are committed for roots.
- Every variable has a description, and validation where a wrong value is plausible. Every output is described.
- `default_tags` on providers add `platform`, `environment`, `managed-by`, `cost-center` and `repo`. Tenant resources add `tenant` and `cost-center` (activate both as **cost allocation tags**).
- `allowed_account_ids` makes Terraform refuse to touch the wrong account.
- No secrets in variables or state: RDS manages its own master password, and tenant DB passwords are ephemeral and written with write-only arguments.
