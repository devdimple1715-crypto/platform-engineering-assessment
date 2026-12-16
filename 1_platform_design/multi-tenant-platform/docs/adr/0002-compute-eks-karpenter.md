# ADR-0002: EKS with a managed core node group plus Karpenter for tenant capacity

- **Status:** Accepted

## Decision

- **Control plane:** EKS, version pinned to **standard support** (`upgrade_policy = STANDARD`; extended support costs roughly 6× the control-plane fee). Private endpoint, API-only authentication (Access Entries), KMS envelope encryption of Secrets, all control-plane log types on.
- **Core managed node group:** 3× Graviton `m7g.large` on-demand, one per AZ, tainted `CriticalAddonsOnly`. It runs Karpenter, CoreDNS, ArgoCD, Kyverno, ESO and the OTel gateway, so the components that provision capacity never depend on the capacity they provision.
- **Karpenter v1** for every tenant workload:
  - `shared-spot` (weight 100) and `shared-on-demand` (weight 10) NodePools; arm64 and amd64; c/m/r families, generation 6 and newer.
  - Consolidation `WhenEmptyOrUnderutilized`, `expireAfter` of 14 days for patching, and disruption budgets that freeze consolidation during business hours.
  - Interruption handling via an SQS queue fed by EventBridge.
- **Dedicated NodePools** per `tier: dedicated` tenant (taint plus Kyverno toleration guard).

## Alternatives considered

| Option | Why not (as the default) |
|--------|--------------------------|
| Managed node groups + Cluster Autoscaler | One instance type per group means many groups for spot diversity; slower, weaker bin-packing; no consolidation. |
| **EKS Auto Mode** | Attractive (AWS-managed Karpenter, add-ons, patching). Adds a fee of roughly 12 % on top of instance cost at our scale and gives less control over AMIs and NodePool tuning. **Revisit in 12 months**, since it could cut platform toil. |
| Fargate | No DaemonSets (breaks the OTel agent and log collection), higher unit cost, slower starts, per-pod ENIs. |
| Self-managed nodes | More toil, no benefit over managed and Karpenter. |

## Why

Karpenter gives the best price and performance for a heterogeneous tenant mix: many instance types, Spot diversification, fast scale-up, and consolidation. Graviton is about 20 % cheaper than comparable x86 for the same work. Multi-arch NodePools let teams move at their own pace; Kyverno and CI build multi-arch images.
