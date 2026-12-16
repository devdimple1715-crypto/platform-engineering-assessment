# ADR-0006: Workload identity, secrets and data-tenancy strategy

- **Status:** Accepted

## Decisions

1. **EKS Pod Identity** is the default workload identity. Each tenant has one role, and the trust policy is conditioned on the `kubernetes-namespace` and `eks-cluster-name` session tags. Every tenant role has a **permissions boundary**: it can never touch IAM, KMS key policies or bucket policies, and ABAC denies access to resources tagged with another tenant.
   *Alternative:* IRSA everywhere. It works, but needs per-role OIDC trust edits and is harder to scale past 50+ roles per cluster. We keep **IRSA only for External Secrets SecretStores**, because a namespaced SecretStore's JWT auth needs the tenant's own SA token.
2. **Secrets** live in AWS Secrets Manager under `tenants/<name>/*`, encrypted with the tenant's KMS key, and are synced by **External Secrets** through a **namespaced SecretStore**. Tenants never read Kubernetes Secrets of other namespaces, and the developer Role has no `secrets` verbs.
   *Alternative:* Sealed Secrets or SOPS in Git. Rotation and audit are weaker, and key management is on us.
3. **RDS PostgreSQL: database per tenant on a shared Multi-AZ instance.** Each tenant gets its own login role and `REVOKE CONNECT ... FROM PUBLIC`, and its credentials are in that tenant's secret. The password is generated as an *ephemeral* value and written with a *write-only* argument, so it is **never stored in Terraform state**.

   | Option | Isolation | Cost | Ops |
   |--------|-----------|------|-----|
   | Schema per tenant | weakest (shared catalog) | lowest | migrations collide |
   | **DB per tenant, shared instance** | good (separate catalogs and roles) | low | one instance to tune |
   | Instance per tenant | strongest | ~20-50× | many instances |

   We shard to a second instance around 25 tenants, or when CPU stays above 60 %. Tenants with heavy or regulated data get their own instance from the same module.
4. **S3:** a shared `tenant-data` bucket with a `tenants/<name>/` prefix per tenant. The IAM policy confines each role to its prefix, and **the bucket policy denies PutObject unless the tenant's own KMS key is used**. That blocks even a mis-scoped role from writing someone else's prefix with the wrong key.
   *Alternative:* a bucket per tenant. Cleaner, but bucket sprawl means 50+ policies, replication configs and quotas. We use it only for teams with special retention needs.
