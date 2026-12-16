# Cost Estimate — eu-central-1 (monthly, USD)

> **These are approximate estimates, not quotes.** Unit prices are approximate **eu-central-1 (Frankfurt) on-demand list prices** as I recall them. They have **not** been checked against a live calculator for this document. Before any budget decision, re-price everything in the [AWS Pricing Calculator](https://calculator.aws/) and against your New Relic contract. Every line states its quantity assumption, so it can be re-priced mechanically.
> Excluded: taxes, Enterprise Support (~3-10 % of spend), GitHub licences and Actions minutes, AWS Organizations / Identity Center (free), staff costs.

## 1. Sizing assumptions

| Assumption | 20 teams | 50 teams | Basis |
|------------|---------:|---------:|-------|
| Requested vCPU (prod, all tenants) | 200 | 500 | ~10 vCPU per team average |
| Provisioned vCPU (75 % bin-packing with Karpenter) | ~267 | ~667 | consolidation keeps utilisation high |
| Node equivalent | 34 × 8-vCPU | 84 × 8-vCPU | m7g/c7g/r7g.2xlarge-class mix |
| Spot / on-demand split | 70 / 30 | 70 / 30 | stateless services on spot, stateful and critical on on-demand |
| RDS | 1 × db.r7g.large Multi-AZ, 200 GB | 2 × db.r7g.xlarge Multi-AZ, 1 TB | DB per tenant, sharded at ~25 |
| S3 stored (artifacts, tenant data, velero) | 2 TB | 5 TB | |
| Internet egress | 1 TB | 3 TB | |
| Cross-AZ traffic | 5 TB | 12 TB | node-local OTel agent and topology-aware routing reduce this |
| NAT-processed data | 1 TB | 2.5 TB | ECR, S3 and AWS APIs go through VPC endpoints |
| Telemetry ingest into New Relic (after sampling and filtering) | 2 TB | 5 TB | ~100 GB per team per month |
| New Relic users | 10 full platform, 60 core | 20 full platform, 150 core | others are free basic users |

## 2. Unit prices used (approximate, eu-central-1)

| Item | Unit price used | Pricing page |
|------|-----------------|--------------|
| EKS control plane (standard support) | 0.10 /h | https://aws.amazon.com/eks/pricing/ |
| m7g.large on-demand | ~0.096 /h | https://aws.amazon.com/ec2/pricing/on-demand/ |
| 8-vCPU Graviton (m7g.2xlarge-class) on-demand | ~0.38 /h | same |
| same, Spot (varies hourly) | ~0.14 /h (~60-65 % off) | https://aws.amazon.com/ec2/spot/pricing/ |
| gp3 EBS | ~0.095 /GB-mo | https://aws.amazon.com/ebs/pricing/ |
| NAT gateway | ~0.052 /h + ~0.052 /GB | https://aws.amazon.com/vpc/pricing/ |
| Interface VPC endpoint | ~0.012 /h per AZ + 0.01 /GB | https://aws.amazon.com/privatelink/pricing/ |
| ALB | ~0.027 /h + ~0.008 /LCU-h | https://aws.amazon.com/elasticloadbalancing/pricing/ |
| WAF | 5 /ACL + 1 /rule + 0.60 /M requests | https://aws.amazon.com/waf/pricing/ |
| RDS PostgreSQL db.r7g.large Single-AZ (Multi-AZ = ×2) | ~0.28 /h | https://aws.amazon.com/rds/postgresql/pricing/ |
| RDS gp3 storage (Multi-AZ = ×2) | ~0.137 /GB-mo | same |
| S3 Standard | ~0.0245 /GB-mo | https://aws.amazon.com/s3/pricing/ |
| ECR storage / Inspector image scan | 0.10 /GB-mo / ~0.09 per image, ~0.01 per rescan | https://aws.amazon.com/ecr/pricing/, https://aws.amazon.com/inspector/pricing/ |
| Secrets Manager / KMS | 0.40 /secret-mo / 1 /key-mo | https://aws.amazon.com/secrets-manager/pricing/, https://aws.amazon.com/kms/pricing/ |
| CloudWatch Logs ingest | ~0.63 /GB | https://aws.amazon.com/cloudwatch/pricing/ |
| Data transfer: internet out / cross-AZ / cross-region | ~0.09 /GB / 0.01 /GB each way / 0.02 /GB | https://aws.amazon.com/ec2/pricing/on-demand/#Data_Transfer |
| New Relic data ingest (beyond 100 GB free) | ~0.40 /GB (original data option) | https://newrelic.com/pricing |
| New Relic full platform user / core user | ~349 / ~49 per user-mo (list, annual Pro) | https://newrelic.com/pricing |

## 3. Monthly estimate — production

| Line item | Quantity (20 → 50 teams) | **20 teams** | **50 teams** |
|-----------|--------------------------|------------:|------------:|
| EKS control plane | 1 cluster | 73 | 73 |
| Core node group | 3× m7g.large → 3× m7g.xlarge | 210 | 420 |
| **Tenant nodes (Karpenter)** | 34 → 84 node-equivalents, 70 % spot | **5,276** | **13,036** |
| EBS (node root volumes) | 80 GB per node | 273 | 668 |
| NAT gateways | 3 × 730 h + data | 167 | 247 |
| VPC interface endpoints | 13 endpoints × 3 AZ (S3 data also ~0.01 /GB) | 356 | 376 |
| ALB | 1 shared ALB + LCUs | 80 | 150 |
| AWS WAF | 1 ACL, 5 rules, 100 M → 250 M requests | 70 | 160 |
| **RDS PostgreSQL** | compute + storage + cross-region backups | **504** | **2,010** |
| S3 (+ CRR replicas, requests) | 2 TB → 5 TB | 105 | 260 |
| ECR + Inspector scanning | 500 GB, ~2k pushes/mo → 1.2 TB, ~5k | 280 | 650 |
| Secrets Manager | ~100 → 250 secrets | 40 | 100 |
| KMS | ~28 → 70 keys + requests | 30 | 70 |
| CloudWatch Logs (EKS audit, flow, WAF) | ~180 GB → 380 GB | 120 | 250 |
| Data transfer (egress, cross-AZ, cross-region) | see sizing | 190 | 510 |
| Velero / EBS snapshots | 500 GB → 1.3 TB | 27 | 70 |
| **AWS subtotal (prod)** | | **≈ 7,800** | **≈ 19,000** |
| New Relic ingest | (2 TB − 100 GB) / (5 TB − 100 GB) × 0.40 | 760 | 1,960 |
| New Relic users | 10 full + 60 core / 20 full + 150 core | 6,430 | 14,330 |
| **New Relic subtotal** | | **≈ 7,200** | **≈ 16,300** |
| **Total prod (list price)** | | **≈ 15,000** | **≈ 35,300** |
| **Per team per month** | | **≈ 750** | **≈ 705** |
| Dev environment (≈ 30 % of prod AWS: single NAT, small RDS, fewer nodes) | | ≈ 2,300 | ≈ 5,000 |

**Reading the numbers**

- Tenant compute is about **68 %** of AWS spend, so compute is where optimisation pays.
- **New Relic users**, not data, dominate observability cost. User type assignment is the biggest lever: most engineers can use *core*, not *full platform*.
- Platform overhead (control plane, core nodes, NAT, endpoints, WAF, KMS) is roughly fixed at **about 1,000 USD**, so it shrinks per team as tenants grow. That economy of scale is why we chose a shared cluster.

## 4. Optimised estimate (after commitments and tuning)

| Lever | 20 teams | 50 teams | Notes |
|-------|---------:|---------:|-------|
| Compute Savings Plan (1-yr, no upfront, ~27 %) on the on-demand share | −770 | −1,900 | covers core nodes and the on-demand tenant share; Spot is unaffected |
| Right-sizing via request-efficiency KPI (−15 % requested CPU) | −790 | −1,950 | Karpenter consolidation turns lower requests into fewer nodes |
| RDS Reserved Instances (1-yr, ~35 %) | −140 | −570 | stable baseline |
| New Relic: negotiate annual commit; enforce core-user default | −1,000 to −2,000 | −3,000 to −5,000 | typical enterprise discounts (assumption) |
| **Optimised total prod** | **≈ 11,300-12,300** | **≈ 25,900-27,900** | |

## 5. Cost optimisation strategies (built in or ready to switch on)

| Strategy | Status in this repo | Effect |
|----------|--------------------|--------|
| **Spot-first Karpenter NodePools**, diversified (c/m/r, arm64 + amd64, gen > 5), interruption queue | ✅ `k8s/platform/karpenter` | ~60-65 % off on-demand for ~70 % of capacity |
| **Graviton by default** (core MNG, NodePools allow arm64) | ✅ | ~20 % better price/performance |
| **Karpenter consolidation** (`WhenEmptyOrUnderutilized`) with business-hours budgets | ✅ | removes idle nodes continuously |
| **VPC endpoints instead of NAT** for ECR, S3, STS, logs, etc. | ✅ `modules/vpc` | avoids ~0.052/GB NAT processing on image pulls (the largest NAT consumer) |
| **NAT per AZ only in prod**, single NAT in dev | ✅ tfvars | −65 USD/mo per non-prod env |
| **S3 lifecycle**: Intelligent-Tiering for tenant data, IA for artifacts, expiry for CI artifacts (180 d) and old versions (90 d), abort MPU | ✅ `modules/s3-artifacts` | |
| **ECR lifecycle**: untagged 7 d, PR builds 14 d, keep last 50 releases | ✅ `modules/cicd` | caps registry growth |
| **EKS standard support only** (`upgrade_policy STANDARD`) | ✅ | avoids ~6× control-plane fee for extended support |
| **Telemetry cost controls**: tail sampling 10 %, filters, metric allow-lists, intervals | ✅ gateway config | ~80 % fewer spans |
| **Per-tenant showback**: `tenant` and `cost-center` tags on every AWS resource, OTel cost dashboard | ✅ tags + dashboard | teams see and own their cost |
| Kubecost / OpenCost for allocation including shared costs | 🔜 optional add-on | finer showback (idle, shared overhead) |
| Savings Plans / RIs | 🔜 after 2-3 months of baseline data | see table above |
| Dev environment scale-to-zero at night (Karpenter `limits` + KEDA cron, RDS stop) | 🔜 | ~40 % off dev |
| VPA in recommendation mode, monthly right-sizing report per team | 🔜 | feeds quota PRs |

## 6. Assumptions & caveats

- All prices are approximate list prices as of writing, may have changed, and are unverified for this document; Spot prices change hourly.
- The workload profile (10 vCPU per team, 2-5 TB telemetry) is assumed. Real numbers come from the first month's showback dashboard.
- The New Relic plan, user mix and EU-region terms depend on contract; the list prices above are assumptions.
- Prod is a single cluster at 50 teams. If a second cell is created early, add ~1,000-1,500 USD/mo of fixed overhead (control plane, core nodes, NAT, endpoints).
