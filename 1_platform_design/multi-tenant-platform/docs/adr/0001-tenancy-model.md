# ADR-0001: Namespace-per-team on a shared EKS cluster (per environment)

- **Status:** Accepted
- **Date:** 2026-12-16

## Context

We have 20+ teams (250+ engineers) today, growing to 50+. Teams are internal, so they share a trust boundary at the company level. Some workloads are regulated (PCI, GDPR-sensitive), and some are noisy batch jobs. We need strong *enough* isolation, low per-team overhead, and self-service onboarding.

## Options

| Option | Isolation | Cost at 50 teams | Ops overhead | Onboarding speed | Notes |
|--------|-----------|------------------|--------------|------------------|-------|
| **A. Namespace per team (shared cluster)** | Soft multi-tenancy: RBAC, quota, NetworkPolicy, PSA, admission, per-tenant IAM/KMS | 1 control plane (~73 USD/mo) + shared, bin-packed nodes | 1 cluster to upgrade/patch | Minutes (1 YAML PR) | Kernel and control plane are shared |
| B. Cluster per team | Hard: separate control plane, nodes, IAM boundary | 50 × 73 USD control planes + 50 × add-on stacks (ingress, OTel, Karpenter, ArgoCD agents) + poor bin-packing → roughly 3-5× compute waste | 50 upgrades/quarter; fleet tooling needed | Hours to days | Strongest isolation; best for untrusted tenants |
| C. vcluster per team | Medium: own API server/etcd per tenant, shared nodes | Shared nodes + ~0.5-1 vCPU / 1 GiB per virtual control plane | New layer to operate (syncer, upgrades, CRD handling) | Minutes | Good when tenants need CRDs/cluster-admin |
| D. Capsule / HNC tenant operators | Same as A, plus multi-namespace tenants | Same as A | Extra operator | Minutes | Useful once teams need many namespaces |

## Decision

**Option A.** One namespace per team, with a 10-layer isolation stack (see [ARCHITECTURE.md §4](../../ARCHITECTURE.md#4-multi-tenancy-model)):

- RBAC through EKS Access Entries, and an ArgoCD AppProject per tenant.
- ResourceQuota and LimitRange; restricted PSA plus Kyverno.
- Default-deny NetworkPolicy.
- Per-tenant Pod Identity role with a permissions boundary, plus a per-tenant KMS key, S3 prefix, database and secrets path.

For **noisy or regulated tenants**, `tier: dedicated` adds a **dedicated Karpenter NodePool with a taint** that only that namespace may tolerate (enforced by Kyverno). That gives node-level (kernel) isolation without a separate control plane.

## Why

- **Cost:** a single control plane and shared Spot capacity with Karpenter consolidation. Bin-packing across 50 teams is where most of the savings are.
- **Operations:** one upgrade train per environment; the platform team of about 5-8 people can run it.
- **Speed:** onboarding is one YAML file. Terraform and an ArgoCD ApplicationSet create everything from it.
- **Isolation is sufficient:** tenants are internal teams, not hostile third parties. The residual risk (a shared kernel on standard nodes, a shared API server) is reduced by PSA restricted, IMDS blocking, and dedicated nodes for sensitive tenants.

## Consequences and escape hatches

- Tenants cannot install CRDs or cluster-scoped resources. They ask the platform team, or we offer **vcluster as an opt-in** for teams that need cluster-admin semantics (for example, operator development).
- API server and etcd load are shared. We monitor and plan for it, and **shard into cells** (more clusters with the same blueprint) at around 50 teams or on the triggers in ARCHITECTURE.md §6.
- A regulator or customer contract that demands hard isolation is served by a **dedicated cluster from the same Terraform modules** (option B for that tenant only).
