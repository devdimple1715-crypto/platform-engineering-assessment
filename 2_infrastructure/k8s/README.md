# Kubernetes manifests (GitOps-managed)

| Path | Purpose |
|------|---------|
| [`charts/tenant/`](charts/tenant) | Helm chart rendered **once per tenant** by the `tenants` ApplicationSet: Namespace (PSA restricted, `tenant.id` label), ResourceQuota, LimitRange, NetworkPolicies (default-deny + allows), Role/RoleBindings, ServiceAccounts, SecretStore + ExternalSecret, AppProject, optional dedicated NodePool. `values.schema.json` validates tenant files. |
| [`rendered/`](rendered) | `make render` output: exactly what ArgoCD applies for each tenant (committed for review, validated in CI). |
| [`platform/argocd/`](platform/argocd) | Root app, `platform` AppProject, `tenants` and `tenant-workloads` ApplicationSets. |
| [`platform/kyverno/`](platform/kyverno) | ClusterPolicies (registries, tags, resources, labels, host access, tolerations, signatures, ESO stores, label immutability). |
| [`platform/karpenter/`](platform/karpenter) | EC2NodeClass + shared spot/on-demand NodePools. |
| [`platform/addons/`](platform/addons) | ArgoCD Applications for Kyverno, External Secrets, Velero, AWS Load Balancer Controller and metrics-server; `gp3` StorageClass. |
| [`platform/rbac/`](platform/rbac) | Platform SRE ClusterRole, discovery role, PriorityClasses. |
| [`platform/external-secrets/`](platform/external-secrets) | Platform-only ClusterSecretStore. |
| [`platform/observability/`](platform/observability) | ArgoCD Applications for the OTel stack and kube-state-metrics. |
| [`platform/velero/`](platform/velero) | Backup schedules. |
| [`values/`](values) | Helm values (ArgoCD) and platform values injected into the tenant chart. |

```bash
make render        # helm template per tenants/*.yaml -> rendered/
make kubeconform   # schema validation incl. CRDs (datree CRDs-catalog)
```
