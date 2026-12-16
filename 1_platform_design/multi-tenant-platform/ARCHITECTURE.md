# Multi-Tenant Application Platform — Architecture

**Scope:** an internal developer platform on AWS **eu-central-1** for **20+ teams / 250+ engineers**, designed to grow to **50+ teams** without re-architecture.
Related: [TRADEOFFS](TRADEOFFS.md) · [ADRs](docs/adr) · [SECURITY](SECURITY.md) · [DR](DR.md) · [COST](COST_ESTIMATE.md) · [Monitoring](../../3_observability/otel-newrelic/MONITORING_STRATEGY.md)

## 1. Goals & non-goals

| Goals | Non-goals (for v1) |
|-------|-------------------|
| Self-service onboarding: **1 YAML file → isolated tenant in < 1 h** | Running hostile / third-party code (would need cluster-per-tenant or sandboxed runtimes) |
| Defence-in-depth tenant isolation (identity, network, compute, data, telemetry) | Active-active multi-region |
| Paved road CI/CD: build → scan → sign → GitOps deploy, no cluster creds in CI | Service mesh (mTLS between services); adopt later if required |
| Per-tenant observability, SLOs and cost showback | Replacing teams' existing app frameworks |
| Linear-ish cost growth; scale 20 → 50+ teams with known triggers | |

## 2. High-level architecture

![High-level architecture](diagrams/01-high-level-architecture.png)

| Layer | Component | Choice | ADR |
|-------|-----------|--------|-----|
| Accounts | AWS Organizations | separate **dev** and **prod** accounts (plus shared-services for state/ECR replication later) | — |
| Network | VPC 10.0.0.0/16 + **100.64.0.0/16 pod CIDR**, 3 AZs; public / private / pods / intra / database subnets; NAT per AZ; 14 VPC endpoints; flow logs | [0005](docs/adr/0005-networking-vpc-cni.md) |
| Edge | Route 53 → **AWS WAF** (managed rules, Log4j, SQLi, IP reputation, rate limit) → shared **ALB** (AWS Load Balancer Controller, IP targets) | — |
| Compute | **EKS 1.34** (private endpoint, API auth mode, KMS secrets) · core MNG (3× m7g.large, tainted) · **Karpenter** NodePools (shared spot / on-demand, dedicated per tenant) | [0002](docs/adr/0002-compute-eks-karpenter.md) |
| Tenancy | Namespace per team + 10 isolation layers | [0001](docs/adr/0001-tenancy-model.md) |
| Delivery | GitHub Actions (OIDC) → ECR (immutable, scan, cosign) → GitOps repo → **ArgoCD** (ApplicationSets, AppProject per tenant) | [0003](docs/adr/0003-gitops-argocd.md) |
| Policy | PSA restricted + **Kyverno** | [0004](docs/adr/0004-policy-as-code-kyverno.md) |
| Identity | IAM Identity Center → **EKS Access Entries**; **Pod Identity** per tenant + permissions boundary; IRSA for ESO | [0006](docs/adr/0006-workload-identity-and-data.md) |
| Data | **RDS PostgreSQL 17 Multi-AZ** (DB per tenant), S3 (artifacts / tenant-data / velero), Secrets Manager, KMS per domain + per tenant | [0006](docs/adr/0006-workload-identity-and-data.md) |
| Observability | **OTel Collector** agent / cluster / gateway → **New Relic EU** (OTLP); dashboards, SLOs, alerts as Terraform | [0007](docs/adr/0007-observability-otel-newrelic.md) |
| DR | RDS PITR + cross-region backup replication, S3 CRR, Velero, IaC → **eu-west-1 pilot light** | [DR.md](DR.md) |

## 3. Request, deploy and control flows

**Request path:** client → Route 53 → WAF → ALB (public subnets) → pod IP (pod subnet, IP target mode) → RDS (database subnets, SG `nodes → rds:5432`) and AWS APIs via VPC endpoints (Pod Identity credentials).

**Deploy path:**

1. A developer pushes to the service repo. GitHub Actions assumes `platform-prod-ci-<tenant>` through OIDC; the trust policy only accepts that tenant's repos on `main` or `v*` tags.
2. The pipeline builds, runs unit tests, scans with **Trivy** (fails on HIGH/CRITICAL), pushes to `ECR <tenant>/<svc>` (immutable tags, Inspector continuous scanning), and **signs with cosign** using a KMS key.
3. The pipeline bumps the image tag in the team's **deploy repo**. ArgoCD (`tenant-workloads` ApplicationSet, AppProject = tenant) syncs it into the namespace. Kyverno verifies registry, tag, resources and (for PCI) the signature.
4. The pipeline emits OTLP telemetry (duration, queue time, result, lead time), and ArgoCD notifications emit deployment events. Together they give **DORA metrics per tenant**.

**Onboarding (self-service):** a team opens a PR adding [`tenants/<team>.yaml`](../../2_infrastructure/tenants/payments.yaml). CI validates it against the JSON schema and renders the chart. After platform approval and merge:

- **Terraform** creates IAM roles, the KMS key, ECR repos, the DB secret, the access entry and the CI role;
- **ArgoCD** creates the namespace, quota, LimitRange, NetworkPolicies, RBAC, SecretStore, AppProject and (if dedicated) the NodePool;
- **New Relic Terraform** creates the tenant workload, SLO, alert policy and routing.

No ticket and no manual step.

## 4. Multi-tenancy model

**One team = one namespace = one `tenant.id`.** The namespace name, the label `tenant.id`, the IAM tag `tenant`, the S3 prefix, the secrets path, the KMS alias, the DB name, the ECR namespace, the ArgoCD project and the New Relic workload are all derived from the same string in the tenant YAML. That keeps the mental model simple and makes every control auditable with a single grep.

| Concern | Control | Where |
|---------|---------|-------|
| Human access | SSO role → Access Entry → group `tenant:<t>:developers` → namespaced Role (no Secrets; no `exec` for PCI) | [tenant module](../../2_infrastructure/terraform/modules/tenant-namespace/main.tf), [rbac.yaml](../../2_infrastructure/k8s/charts/tenant/templates/rbac.yaml) |
| Deploy scope | AppProject: own repo + namespace, no cluster kinds, cannot edit Quota/NetPol/RBAC | [appproject.yaml](../../2_infrastructure/k8s/charts/tenant/templates/appproject.yaml) |
| Fair share | ResourceQuota (CPU/mem/pods/PVC, **LB & NodePort = 0**), LimitRange defaults, PriorityClasses | [quota.yaml](../../2_infrastructure/k8s/charts/tenant/templates/quota.yaml) |
| Noisy / regulated | `tier: dedicated` → own Karpenter NodePool + taint; Kyverno lets only that namespace tolerate it | [nodepool.yaml](../../2_infrastructure/k8s/charts/tenant/templates/nodepool.yaml), [policies.yaml](../../2_infrastructure/k8s/platform/kyverno/policies.yaml) |
| Pod hardening | PSA `restricted` enforce + Kyverno (ECR-only, no latest, no host access, signed images for PCI) | namespace labels, Kyverno |
| Network | default-deny all; allow DNS, same-namespace, ingress/observability namespaces, OTel egress, VPC endpoints, RDS, **explicitly declared** cross-tenant callers and egress CIDRs | [networkpolicies.yaml](../../2_infrastructure/k8s/charts/tenant/templates/networkpolicies.yaml) |
| AWS access | Pod Identity role trusted only for `kubernetes-namespace=<t>`; boundary; ABAC deny on other tenants' tagged resources; IMDS hop limit 1 | tenant + iam-rbac modules |
| Data | per-tenant KMS key; S3 prefix + bucket-policy key enforcement; DB per tenant; secrets `tenants/<t>/*` via namespaced SecretStore | tenant, s3-artifacts, rds modules |
| Telemetry | `tenant.id` on every signal from the namespace label; PCI → separate NR account; per-tenant workload, dashboards variable, alert policy | [collector configs](../../3_observability/otel-newrelic/collector) |

## 5. Environments

| | dev | prod |
|-|-----|------|
| Account | separate | separate |
| VPC | 10.10.0.0/16 | 10.0.0.0/16 (non-overlapping for future TGW) |
| NAT | 1 (cost) | 3 (per AZ) |
| EKS API | private + allow-listed public | **private only** (VPN / in-VPC runners) |
| RDS | single-AZ db.t4g.medium, 7 d PITR | Multi-AZ db.r7g.large, 14 d PITR, cross-region backups |
| DR replication | off | on (eu-west-1) |
| Upgrades | first | +2 weeks after dev |

## 6. Scalability: 20 → 50+ teams

| Limit / risk | At 20 teams | Mitigation built in | Trigger → next step |
|--------------|-------------|---------------------|---------------------|
| **Pod IPs** | ~4k pods | prefix delegation + **100.64.0.0/16 secondary CIDR** (~49k pod IPs) separate from node subnets | > 60 % pod-subnet use → add another /16 secondary CIDR or move cell 2 to IPv6 |
| **Node IPs / ENIs** | ~40 nodes | /20 private subnets (~12k IPs) | n/a before cell split |
| **API server / etcd** | low | ApplicationSets (not N×Apps by hand); `k8sattributes` node-filtered; Karpenter batching; EKS control plane auto-scales | p99 API latency > 1 s, or etcd DB > 4 GB, or > ~3k nodes / 100k objects per kind → **new cell** |
| **ArgoCD** | ~100 apps | controller **sharding** (3 → N), repo-server HPA, `create-update` policy | > ~400 apps per shard or reconcile p95 > 2 min → add a shard; per-cell ArgoCD at cell split |
| **Quota management** | manual YAML | quota in the tenant file (PR); dashboards show quota usage %; alerts at 85/95 % | monthly right-sizing report from request-efficiency KPIs; later automated by a VPA-recommendation bot |
| **Kyverno** | 3 replicas | HA admission controller, `failurePolicy: Fail` only for security policies | admission latency p99 > 500 ms → scale replicas / move simple checks to ValidatingAdmissionPolicy |
| **RDS** | 1 instance | DB per tenant; Performance Insights; storage autoscaling | ~25 DBs or CPU > 60 % sustained → **second instance (shard)**; heavy tenants → own instance / Aurora |
| **Telemetry volume** | ~2 TB/mo | tail sampling, filters, metric allow-lists, gateway HPA 3 → 12 | per-tenant ingest showback; ingest alert per tenant |
| **Blast radius** | 1 cluster/env | PDBs, topology spread, Karpenter disruption budgets | > ~50 teams, or a team with a conflicting upgrade cadence → **cell-based architecture** |
| **Cost allocation** | tags | `tenant`, `cost-center` tags on every AWS resource (activated as cost-allocation tags); OTel showback dashboard; Kubecost/OpenCost optional | — |

### Cell-based architecture (> ~50 teams)

A **cell** is one complete copy of this blueprint: VPC, EKS, ArgoCD shard, OTel gateway, RDS shards, all built from the same modules with a different `cell` variable. Tenants are assigned to cells by a `cell:` field in their YAML (default: the least-loaded cell). Shared services stay global: ECR (with replication), the New Relic accounts, the GitHub org and the identity center.

Cells cap the blast radius and API-server load, and allow staggered upgrades (canary cell first). Cross-cell calls go through internal ALBs or VPC Lattice.

*Alternative considered:* scaling a single cluster to 100+ teams. It is technically possible, but upgrades and incidents then become all-or-nothing events.

## 7. Platform team operating model

- **Golden path:** a tenant YAML, a reference CI workflow ([`ci-examples/`](../../2_infrastructure/ci-examples/tenant-service-pipeline.yml)) and a deploy-repo template. Teams own everything inside their namespace and get paged for their own SLOs.
- **Platform SLOs:** deployment success 99 %, pipeline p95 < 15 min, tenant onboarding < 1 h, zero unattributed telemetry.
- **Change management:** all changes are PRs. CI runs fmt, validate, tflint, checkov, kubeconform and the OTel validator. Terraform plans are reviewed, and production applies run from an in-VPC runner.

## 8. Assumptions

- Teams are internal and trusted at the company level; no tenant runs untrusted third-party code.
- AWS IAM Identity Center already exists with one permission set per team (its role ARN goes in the tenant YAML).
- GitHub is the SCM (an org with Actions); a VPN or Transit Gateway gives engineers and runners access to the private EKS API.
- An average team needs ~10 vCPU of requested compute in prod at 20 teams (used for sizing and cost).
- EKS 1.34 and the add-on/chart versions pinned here are current at writing time; bump them to the latest standard-support versions at implementation.
- Placeholder account IDs (`111122223333`, `444455556666`), domains and org names stand in for real values.
