# ADR-0003: GitOps with ArgoCD (App-of-Apps + ApplicationSets), CI on GitHub Actions with OIDC

- **Status:** Accepted

## Decision

- Terraform installs only **Karpenter + ArgoCD + one root Application**. Everything else in the cluster (add-ons, policies, tenants, observability) is reconciled by ArgoCD from Git.
- **ApplicationSet `tenants`** (git files generator over `2_infrastructure/tenants/*.yaml`) renders the tenant Helm chart for each team.
- **ApplicationSet `tenant-workloads`** points at each team's deploy repo, constrained by the team's **AppProject**: its own repo, its own namespace, no cluster-scoped kinds, and no Quota, NetworkPolicy or RBAC objects.
- **CI is GitHub Actions** with **OIDC to a per-tenant IAM role**, scoped by `repo:<org>/<repo>:ref:refs/heads/main` (and `v*` tags). It builds, tests, scans (Trivy), pushes to an immutable ECR repo, signs with cosign/KMS, then bumps the tag in the deploy repo. **CI never talks to the cluster.**
- Scaling: application-controller **sharding** (3 replicas, consistent hashing; add a shard per ~15-20 tenants or ~1,500 apps), repo-server HPA, and `applicationsetcontroller.policy: create-update` so a generator bug can never mass-delete apps.

## Alternatives considered

| Option | Why not |
|--------|---------|
| Flux | Equally capable. ArgoCD's UI, AppProjects (tenant RBAC boundary) and ApplicationSets map more directly onto self-service multi-tenancy. |
| Push-based deploys from CI (`kubectl` / `helm` in pipelines) | CI would need cluster credentials (a large blast radius), there is no drift correction, and the audit trail is weaker. |
| CodePipeline / CodeBuild | Viable, and the same IAM/ECR modules work with it. GitHub Actions is where developers already are; OIDC removes static keys. Teams that need AWS-native CI can use CodeBuild with the same per-tenant role pattern. |

## Why

Git becomes the single audit log and rollback mechanism. Tenants get self-service without cluster credentials. Platform-wide changes, such as a new NetworkPolicy for all tenants, are one PR that ArgoCD fans out.
