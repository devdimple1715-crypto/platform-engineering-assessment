# Multi-Tenant Application Platform on AWS EKS (eu-central-1)

A production-minded internal developer platform for **20+ engineering teams (250+ engineers)** that scales to **50+ teams**. It provides:

- namespace-per-team isolation;
- self-service onboarding from a single YAML file;
- GitOps delivery with ArgoCD and GitHub Actions over OIDC;
- per-tenant security, cost and observability, via OpenTelemetry to New Relic EU.

![High-level architecture](1_platform_design/multi-tenant-platform/diagrams/01-high-level-architecture.png)

## Repository map

| # | Deliverable | Start here |
|---|-------------|-----------|
| 1 | **Platform design**: architecture, tenancy and isolation model, scaling 20 → 50+, trade-offs and ADRs, cost, DR, security | [`1_platform_design/multi-tenant-platform/ARCHITECTURE.md`](1_platform_design/multi-tenant-platform/ARCHITECTURE.md) |
| | High-level architecture diagram (PNG) | [`diagrams/`](1_platform_design/multi-tenant-platform/diagrams) |
| | Cost estimate at 20 and 50 teams + optimisation levers | [`COST_ESTIMATE.md`](1_platform_design/multi-tenant-platform/COST_ESTIMATE.md) |
| | Trade-offs and ADRs 0001-0007 | [`TRADEOFFS.md`](1_platform_design/multi-tenant-platform/TRADEOFFS.md) |
| | Security model and best practices · Disaster recovery | [`SECURITY.md`](1_platform_design/multi-tenant-platform/SECURITY.md) · [`DR.md`](1_platform_design/multi-tenant-platform/DR.md) |
| 2 | **Infrastructure as Code**: Terraform modules (VPC, EKS + Karpenter, tenant, CI/CD, RDS, S3, IAM/RBAC, SGs, KMS) and dev/prod environments | [`2_infrastructure/terraform/README.md`](2_infrastructure/terraform/README.md) |
| | Kubernetes: tenant Helm chart, Kyverno, Karpenter, ArgoCD ApplicationSets, RBAC | [`2_infrastructure/k8s/README.md`](2_infrastructure/k8s/README.md) |
| | Tenant onboarding files (the self-service interface) | [`2_infrastructure/tenants/`](2_infrastructure/tenants) |
| | Reference tenant CI pipeline (build, scan, sign, GitOps, telemetry) | [`2_infrastructure/ci-examples/`](2_infrastructure/ci-examples/tenant-service-pipeline.yml) |
| 3 | **Observability**: OTel Collector configs and manifests, New Relic dashboards (JSON), SLOs and burn-rate alerts (Terraform), monitoring strategy | [`3_observability/otel-newrelic/README.md`](3_observability/otel-newrelic/README.md) |
| | Helper scripts behind `make render` and `make otel-validate` (also run in CI) | [`scripts/`](scripts) |

## Design at a glance

| Topic | Decision |
|-------|----------|
| Tenancy | **1 team = 1 namespace** on a shared EKS cluster per environment; a dedicated tainted Karpenter NodePool for noisy or regulated teams; cells beyond ~50 teams ([ADR-0001](1_platform_design/multi-tenant-platform/docs/adr/0001-tenancy-model.md)) |
| Isolation | Access Entries + namespaced RBAC · AppProject per tenant · Quota/LimitRange · PSA restricted + Kyverno · default-deny NetworkPolicy · Pod Identity role per tenant + permissions boundary + ABAC · per-tenant KMS key, S3 prefix, DB, secrets path · `tenant.id` on all telemetry |
| Compute | EKS 1.34, private endpoint · core Graviton MNG · Karpenter spot-first (70/30) with consolidation · 3 AZs |
| Network | VPC with public/private/pod/intra/db subnets · **100.64/16 secondary pod CIDR + prefix delegation** · NAT per AZ · 14 VPC endpoints · WAF |
| Delivery | GitHub Actions → OIDC → per-tenant ECR (immutable, scanned, cosign-signed) → deploy repo → ArgoCD ApplicationSets |
| Data | RDS PostgreSQL Multi-AZ (DB per tenant, PITR, cross-region backups) · S3 SSE-KMS + CRR · Secrets Manager + External Secrets |
| Observability | OTel agent/cluster/gateway → New Relic EU (OTLP) · DORA + pipeline metrics · SLOs with multi-window burn-rate alerts · PCI data routed to a separate NR account |
| DR | Multi-AZ automatic; eu-west-1 pilot light, **RTO 4 h / RPO ≤ 15 min** |
| Cost (prod, list) | ≈ **15k USD/mo at 20 teams**, ≈ **35k at 50** (≈ 11-12k / 26-28k optimised); New Relic users are the largest single line |

## Quick start (local validation; no AWS account needed)

```bash
# tools: terraform >= 1.11, tflint, checkov, kubeconform, helm, python3 (+ graphviz & 'diagrams' for diagrams)
make help
make fmt-check validate   # terraform fmt + validate (all modules, envs, New Relic config)
make lint                 # tflint + checkov + kubeconform (renders tenant chart first)
make otel-validate        # otelcol-contrib validate (local binary or Docker)
make diagrams             # re-render the PNG diagram
```

To deploy for real, see [`2_infrastructure/terraform/README.md`](2_infrastructure/terraform/README.md). **Nothing in this repository has been applied to an AWS account.**

## Onboard a new team (self-service)

```bash
cp 2_infrastructure/tenants/checkout.yaml 2_infrastructure/tenants/<team>.yaml   # edit name, owners, quota
make render kubeconform                                                         # preview what ArgoCD will apply
git checkout -b onboard-<team> && git add 2_infrastructure/tenants 2_infrastructure/k8s/rendered
git commit -m "feat(tenant): onboard <team>"                                    # open a PR
```

On merge, Terraform creates the AWS side (IAM, KMS, ECR, secrets, access) and ArgoCD creates the Kubernetes side (namespace, quota, policies, RBAC, AppProject). New Relic Terraform adds the tenant's SLOs, alerts and routing.

## CI

[`.github/workflows/ci.yml`](.github/workflows/ci.yml) runs on every PR: `terraform fmt -check`, `terraform validate` (all roots and modules), `tflint`, `checkov` (Terraform and rendered Kubernetes), tenant-file schema checks, `kubeconform`, `otelcol validate`, and dashboard regeneration drift.
