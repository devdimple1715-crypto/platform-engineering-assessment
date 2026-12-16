# Security Model & Best Practices

## 1. Threat model (summary)

| Threat | Example | Primary controls |
|--------|---------|------------------|
| Tenant reads or alters another tenant's workloads | `kubectl get secrets -n other-team` | namespaced RBAC via Access Entries; AppProject scope; no Secret verbs |
| Lateral movement | compromised pod calls another team's service or DB | NetworkPolicy default-deny; SG tiers; DB per tenant with its own role |
| Cloud credential theft | pod reads node instance-profile credentials | IMDSv2 with **hop limit 1**; Pod Identity per tenant; permissions boundary; ABAC |
| Privilege escalation via pod spec | privileged container, hostPath, hostNetwork | PSA restricted (enforced) + Kyverno `disallow-host-access` |
| Supply-chain compromise | unscanned or unsigned image, mutable tags | ECR-only, immutable tags, scan-on-push and Inspector, Trivy gate, cosign signing and verification (PCI) |
| CI credential leakage | long-lived AWS keys in GitHub | GitHub OIDC; per-tenant role restricted to repo and branch; 1 h sessions |
| Noisy-neighbour DoS | one tenant exhausts nodes or the API | ResourceQuota, LimitRange, PriorityClasses, dedicated NodePools, `services.loadbalancers=0` |
| Data exposure | public bucket, unencrypted data, secret in tfstate | S3 public access block, TLS-only bucket policies, SSE-KMS per tenant, **write-only secret arguments**, RDS-managed master password |
| Telemetry leakage | PII or tokens shipped to SaaS | gateway `attributes/scrub`; EU endpoint; PCI in a separate account |
| Insider / break-glass misuse | admin acting outside change control | break-glass role (MFA, 1 h) **pages on every use**; CloudTrail; EKS audit logs (1 y) |

## 2. Identity & access

| Persona | AWS | Kubernetes | Notes |
|---------|-----|------------|-------|
| Tenant developer | team SSO permission set (account-level read and own resources) | `tenant:<t>:developers` → Role in own namespace: read workloads, restart/scale, exec (non-PCI); **no Secrets, no RBAC/NetPol/Quota edits** | changes go through GitOps |
| Tenant viewer / auditor | read-only SSO | `tenant:<t>:viewers` → `view` | |
| SRE on-call | SRE read-only SSO | `platform:sre` → read all except Secrets, cordon/drain | |
| Platform admin | PlatformAdmin SSO | `AmazonEKSClusterAdminPolicy` (Access Entry) | prod applies only via CI runner |
| Break-glass | `platform-prod-break-glass` (MFA ≤ 15 min old, 1 h) | cluster admin via the same role | EventBridge rule → page |
| Workloads | Pod Identity role per tenant (+ boundary) | `<t>-workload` SA, `automountServiceAccountToken: false` by default | |
| CI | `platform-prod-ci-<t>` via OIDC (repo + `main`/`v*`) | **none**: CI never talks to the cluster | |

- Cluster auth mode is **API only** (no `aws-auth` ConfigMap drift), and `bootstrap_cluster_creator_admin_permissions = false`, so no hidden admin exists.
- The **permissions boundary** (`iam-rbac` module) caps every tenant and CI role. It denies `iam:*`, `organizations:*`, KMS key-policy and deletion actions, bucket policy, encryption and versioning changes, CloudTrail/Config/GuardDuty changes, and any action on resources tagged with a different `tenant` (ABAC on `aws:PrincipalTag/tenant`).

## 3. Network security

- **Private EKS endpoint** in prod; API access only from `admin_cidrs` (VPN / in-VPC runners).
- Control-plane ENIs and RDS sit in **intra/database subnets with no internet route**.
- Security group tiers: `internet → ALB:443 → nodes/pods → RDS:5432`; the endpoint SG allows only 443 from the VPC and pod CIDRs; the default SG is locked down.
- **NetworkPolicy default-deny** in every tenant namespace and in `observability`. Cross-tenant traffic is opt-in on **both sides**: the callee lists the caller (`allowIngressFromNamespaces`) and the caller lists the callee (`allowEgressToNamespaces`). Internet egress is limited to declared CIDRs.
- **AWS WAF** on the shared ALB: IP reputation, Common, KnownBadInputs (Log4j), SQLi, and a rate limit of 2,000 requests per 5 min per IP. Logs go to CloudWatch (KMS, 1 y) with the `authorization` header redacted.
- VPC flow logs (all traffic, 60 s aggregation, KMS, 1 y).

## 4. Data protection

| Asset | At rest | In transit | Access |
|-------|---------|------------|--------|
| K8s Secrets | KMS envelope encryption (EKS) | TLS | ESO-synced only; developers have no Secret verbs |
| RDS | KMS (rds key), Performance Insights KMS | `rds.force_ssl=1` | per-tenant DB and role; master password managed by RDS in Secrets Manager |
| S3 | SSE-KMS + bucket keys; per-tenant key enforced on `tenants/<t>/` | `aws:SecureTransport` deny | prefix-scoped IAM; public access block; owner-enforced |
| Secrets Manager | per-tenant KMS key | TLS | `tenants/<t>/*` via the tenant's IRSA SecretStore |
| ECR | KMS | TLS | push: tenant CI role on `<t>/*`; pull: node role |
| Logs | KMS (logs key) | TLS | CloudWatch IAM |
| Terraform state | S3 SSE-KMS, versioned, native lock | TLS | platform CI role only; **contains no secrets** (write-only arguments, RDS-managed password) |

All KMS keys have rotation enabled, a 30-day deletion window, and narrow key policies (account admin plus the specific consumers).

## 5. Supply chain

1. Pipeline runs Trivy and fails on fixable HIGH/CRITICAL; ECR scans on push, and Inspector **continuous** rescanning picks up new CVEs.
2. Tags are **immutable**; deploys reference the full tag. Kyverno `mutateDigest` pins PCI images to digests.
3. **cosign** signs with an asymmetric KMS key (`ECC_NIST_P256`). Only CI roles can call `kms:Sign`, and Kyverno verifies signatures for PCI namespaces (rolling out to all tenants).
4. Kyverno allows images only from the platform ECR. Public images (for example, base images) are mirrored through ECR pull-through cache (follow-up).
5. The Terraform providers are pinned, and lock files are committed for the root configs. All modules are local, so there is no third-party module supply chain.

## 6. Detection & audit

- EKS control-plane logs (api, **audit**, authenticator, controllerManager, scheduler) go to CloudWatch with KMS encryption and 1-year retention.
- CloudTrail (organization trail, assumed to exist) and GuardDuty **EKS Protection + Runtime Monitoring** (recommended, account-level, outside this repo).
- Kyverno PolicyReports become `kyverno_policy_results` metrics in New Relic, with a per-tenant violations panel.
- The break-glass assume event triggers an EventBridge rule, which notifies the `security-alerts` SNS topic (`security_alert_emails`; subscribe the paging tool there).

## 7. Best-practices checklist (enforced or implemented)

- [x] No static AWS keys anywhere (OIDC for CI, Pod Identity/IRSA for pods, SSO for humans)
- [x] No secrets in Git, tfvars or Terraform state (write-only arguments, RDS-managed password, ExternalSecrets, NR key from Secrets Manager)
- [x] `allowed_account_ids` on providers; refuses to run against the wrong account
- [x] IMDSv2 required, hop limit 1, on both core and Karpenter nodes
- [x] PSA restricted enforce; Kyverno guardrails; namespace labels immutable
- [x] Default-deny NetworkPolicy; no LoadBalancer/NodePort for tenants
- [x] Encryption everywhere with customer-managed keys, with rotation
- [x] Least-privilege IAM scoped by tenant, plus a permissions boundary and ABAC
- [x] Private API endpoint, private data subnets, WAF at the edge
- [x] Audit logging with 1-year retention; break-glass alerting
- [ ] Follow-ups: ECR pull-through cache, cosign verification for all tenants, Secrets Manager rotation Lambda for tenant DB credentials, GuardDuty Runtime Monitoring, Secrets/ECR cross-region replicas

## 8. Static analysis findings

CI runs `terraform validate`, `tflint` (recommended preset plus the AWS ruleset), **checkov** (Terraform and rendered Kubernetes) and `kubeconform`. Current result: **0 failed checks**. Every suppression is listed and justified:

| Check | Where | Justification |
|-------|-------|---------------|
| CKV_TF_1 (module commit hash) | global | only local modules are used |
| CKV2_AWS_5 (SG attached) | global | SGs are created in one module and attached in another (false positive) |
| CKV_AWS_109/111/356 (`Resource "*"`) | KMS key policies | in a key policy, `*` means *this key* |
| CKV_AWS_356 | Karpenter controller policy | EC2 Describe*, pricing and GetInstanceProfile lack resource-level permissions; region-conditioned |
| CKV_AWS_25 (port range incl. 3389) | ALB → nodes rule | the source is the ALB SG, not 0.0.0.0/0 |
| CKV2_AWS_57 (secret rotation) | tenant DB secret | rotation by version bump today; managed rotation Lambda is a tracked follow-up |
| CKV_AWS_18 / CKV_AWS_144 / CKV2_AWS_62 | access-logs bucket, DR replicas | a log bucket can't log to itself; replicas are the replication destination; no event consumers |
| CKV_AWS_21 / CKV2_AWS_6 / CKV_AWS_145 / CKV2_AWS_61 | DR replica buckets | configured in sibling `for_each` resources that checkov can't link |
| CKV_K8S_43 (image digest) | global k8s | tags are immutable in ECR; Kyverno `mutateDigest` pins digests at admission |
| CKV_K8S_15 (pullPolicy Always) | global k8s | `IfNotPresent` with immutable pinned tags is safe and avoids registry dependency on restart |
| CKV_K8S_11 (CPU limits) | global k8s | deliberate: CPU limits cause CFS throttling; we enforce **requests** (scheduling, showback) and **memory limits** |
| CKV_K8S_23/40 | otel-agent | must read root-owned `/var/log/pods` (read-only hostPath); caps dropped, read-only root filesystem, no privilege escalation |
| CKV_K8S_38 | OTel collectors | need the API (k8sattributes, k8s_cluster, kubeletstats) |
| CKV_K8S_35 | otel-gateway | collector config reads the key via `${env:}`; the secret is synced by ESO and never logged |
