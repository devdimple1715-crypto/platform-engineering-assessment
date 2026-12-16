# Key Trade-offs & Decisions

Full reasoning is in the ADRs under [`docs/adr/`](docs/adr). This page summarises them.

| # | Decision | Chosen | Main alternative(s) | Why (one line) | We give up |
|---|----------|--------|---------------------|----------------|------------|
| [0001](docs/adr/0001-tenancy-model.md) | Tenancy model | **Namespace per team**, shared cluster per env; dedicated tainted NodePool for noisy/regulated teams | cluster per team; vcluster | ~3-5× cheaper and one upgrade train; isolation is enough for internal teams | Hard kernel / control-plane isolation by default; tenants can't install CRDs |
| [0002](docs/adr/0002-compute-eks-karpenter.md) | Compute | EKS + core MNG + **Karpenter** (spot-first, Graviton) | MNG + Cluster Autoscaler; EKS Auto Mode; Fargate | Best bin-packing and spot diversity; consolidation | We operate Karpenter ourselves (Auto Mode would remove that) |
| [0003](docs/adr/0003-gitops-argocd.md) | Delivery | **ArgoCD** ApplicationSets + AppProject per tenant; GitHub Actions with OIDC | Flux; push-based CI deploys; CodePipeline | Self-service without cluster creds; drift correction; audit trail | ArgoCD is a critical component to scale (sharding) |
| [0004](docs/adr/0004-policy-as-code-kyverno.md) | Admission policy | PSA restricted + **Kyverno** | OPA Gatekeeper; ValidatingAdmissionPolicy | Readable YAML policies; mutate + verifyImages | A webhook in the admission path (HA + timeouts needed) |
| [0005](docs/adr/0005-networking-vpc-cni.md) | Networking | VPC CNI, prefix delegation, **secondary 100.64/16 pod CIDR**, NetworkPolicy agent; NAT per AZ | Cilium; IPv6; single NAT | AWS-native, no overlay, removes IP exhaustion | No L7/FQDN policy (CIDR allow-lists); NAT ~100 USD/mo |
| [0006](docs/adr/0006-workload-identity-and-data.md) | Identity & data | Pod Identity + boundary + ABAC; ESO namespaced stores; **DB per tenant** on shared RDS; S3 prefix + per-tenant KMS key | IRSA-only; instance per tenant; bucket per tenant | Strong isolation at low cost; secrets never in state | Shared RDS instance is a noisy-neighbour risk (sharding plan) |
| [0007](docs/adr/0007-observability-otel-newrelic.md) | Observability | **OTel collectors** (agent/cluster/gateway) → New Relic EU; PCI to a separate NR account | nri-bundle; AMP + Grafana | Vendor-neutral, single governance point (tenant tag, PII, sampling) | We own collector scaling and upgrades |
| — | Environments | **Separate AWS account per env** (dev, prod); same modules, different tfvars | One account with VPC separation | Blast radius, IAM clarity, clean cost split | Slightly more account plumbing (Org/SSO) |
| — | IaC layout | Local modules plus thin env roots; tenants read from YAML | Terragrunt; community modules | Transparent, reviewable, no external module supply chain | Some duplication between env roots (Terragrunt later if envs > 3) |
| — | Scaling path | Scale up one cluster to ~50 teams, then **cells** (N identical clusters) | One giant cluster; cluster per team | Bounded blast radius and API load, still few clusters | Cross-cell routing/service discovery needed for chatty teams |
| — | DR posture | **Pilot light** in eu-west-1 (backups + CRR + IaC), RTO 4 h / RPO ≤ 15 min | Active-active multi-region | About a tenth of the cost of warm/active standby | Regional outage = hours of degraded service |
