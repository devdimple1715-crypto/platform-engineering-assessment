# Disaster Recovery

## 1. Strategy

**Multi-AZ for availability, pilot light in eu-west-1 for regional disaster.**
Everything in the cluster is reproducible from Git (Terraform plus ArgoCD). What needs real backup is **state**: RDS, S3 objects, persistent volumes, and a few Kubernetes objects that aren't in Git (for example, Karpenter NodeClaims, which are recreated automatically).

*Alternatives considered:*
- **Warm standby** (a scaled-down EKS running in eu-west-1): RTO under 1 h, but about +30-40 % cost.
- **Active-active**: needs multi-region data (Aurora Global, DynamoDB global tables) and global routing; too costly and complex for v1.

Teams whose services need RTO under 1 h can opt into warm standby for their own services later.

## 2. Targets

| Scenario | RTO | RPO | Mechanism |
|----------|-----|-----|-----------|
| Pod / node failure | seconds - 2 min | 0 | ReplicaSets, PDBs, Karpenter replacement |
| **AZ failure** | **< 5 min** (automatic) | 0 | 3 AZs, topology spread, NAT per AZ, RDS Multi-AZ failover (~60-120 s), EKS zonal shift |
| Bad deploy / config | < 15 min | 0 | ArgoCD rollback (Git revert), immutable images |
| Accidental data deletion (DB) | < 1 h | **≤ 5 min** | RDS PITR (14 d) to a new instance |
| Accidental deletion (S3 / namespace) | < 1 h | 0 (versioning) / ≤ 24 h (Velero daily), ≤ 1 h with `backup.hourly: true` | S3 versioning + replicas; Velero restore |
| Cluster loss (corrupt etcd, failed upgrade) | **< 2 h** | ≤ 24 h for PVs (≤ 1 h with `backup.hourly: true`), 0 for Git state | new cluster from Terraform + ArgoCD resync + Velero PV restore |
| **Region loss (eu-central-1)** | **< 4 h** | **≤ 15 min** | pilot light in eu-west-1: replicated RDS backups (PITR), S3 CRR with RTC (15 min SLA), IaC |

## 3. Backup inventory

| Data | Primary protection | Cross-region | Retention | Owner |
|------|--------------------|--------------|-----------|-------|
| RDS PostgreSQL | automated backups + **PITR**, Multi-AZ, final snapshot on delete, deletion protection | `aws_db_instance_automated_backups_replication` → eu-west-1 (KMS key in eu-west-1) | 14 d (prod) | platform |
| S3 artifacts / tenant-data / velero | versioning, noncurrent retention 90 d | **CRR** + Replication Time Control → `*-dr` buckets (eu-west-1, own KMS key) | per lifecycle rules | platform |
| Kubernetes desired state | Git (platform repo, tenant deploy repos) | GitHub (SaaS, multi-region) | forever | everyone |
| Persistent volumes + cluster objects | **Velero** (daily full, hourly for tenants with `backup.hourly: true`), EBS snapshots | velero bucket is CRR-replicated; EBS snapshot copy (Velero plugin config) | 30 d daily / 48 h hourly | platform |
| Secrets | Secrets Manager (managed durability) | **replica secrets** in eu-west-1 (`replica` block, follow-up) | — | platform |
| Terraform state | S3 (versioned, KMS) with native locking | CRR on the state bucket (bootstrap account) | versions 90 d | platform |
| ECR images | ECR (11 9s durability) | ECR **cross-region replication** rule (follow-up, 1 rule) | lifecycle | platform |
| Telemetry | New Relic (SaaS) | n/a | per retention | platform |

## 4. Runbooks

### 4.1 AZ failure (automatic; verify)
1. New Relic: *Platform – Overview → Not-ready nodes* shows nodes in one AZ down.
2. Optionally trigger an **EKS zonal shift** away from the impaired AZ (`aws arc-zonal-shift start-zonal-shift`) so ALB traffic avoids it.
3. Karpenter replaces capacity in the healthy AZs automatically. Check that pending pods drain to 0.
4. RDS: confirm Multi-AZ failover happened (`aws rds describe-events`); apps reconnect through the same endpoint.

### 4.2 Restore a tenant database to a point in time
1. `aws rds restore-db-instance-to-point-in-time --source-db-instance-identifier platform-prod --target-db-instance-identifier platform-prod-pitr-<ticket> --restore-time <UTC>`
2. `pg_dump` the tenant DB from the restored instance, then `pg_restore` it into the production instance (other tenants are untouched; this is a benefit of DB-per-tenant).
3. Delete the temporary instance and record RPO and RTO in the incident.

### 4.3 Accidental namespace or workload deletion
1. ArgoCD self-heals Git-managed objects within minutes. If the namespace itself was deleted (tenant scaffolding), ArgoCD recreates it.
2. Restore PVC data: `velero restore create --from-backup <latest> --include-namespaces <tenant>`.

### 4.4 Cluster rebuild (same region)
1. `terraform apply` with a new `cluster_name` suffix, or the same name after deletion. VPC, RDS and S3 are untouched.
2. Bootstrap installs Karpenter and ArgoCD; the root app syncs all platform add-ons and tenants (~20-40 min).
3. `velero restore` for stateful namespaces. Switch DNS or ALB once health checks pass.

### 4.5 Regional failover to eu-west-1 (declared by incident commander)
1. **Decide:** AWS Health confirms a regional impairment expected to last > 1 h. Freeze deploys.
2. **Infra:** apply `environments/prod` with `region = "eu-west-1"`, `dr_region = "eu-central-1"` and a non-overlapping `vpc_cidr` (separate state key). That gives a VPC, EKS and bootstrap in ~30-45 min.
3. **Data:** restore RDS from the replicated automated backups (`restore-db-instance-to-point-in-time --source-db-instance-automated-backups-arn ...`), ~30-60 min depending on size. Repoint the S3 apps' bucket names to the `-dr` replicas (Helm value `platform.dataBucketSuffix=-dr`).
4. **Workloads:** ArgoCD syncs tenants from Git; images pull from ECR (replicated) or rebuild.
5. **Traffic:** Route 53 failover record or weighted switch to the eu-west-1 ALB.
6. **Fail back:** the reverse procedure after recovery, with a data reconciliation window.

## 5. Testing

| Test | Frequency | Pass criteria |
|------|-----------|---------------|
| Pod / node chaos (AWS FIS: terminate instances, spot interruption) | monthly (dev), quarterly (prod) | SLOs unaffected |
| AZ impairment (FIS AZ power-interruption scenario, or zonal shift) | quarterly | RTO < 5 min, no data loss |
| RDS PITR restore of a tenant DB | monthly, automated | restored DB passes checksum queries |
| Velero restore into a scratch namespace | monthly, automated | app health check passes |
| Full regional failover game day | twice a year | RTO ≤ 4 h, RPO ≤ 15 min measured |

## 6. Assumptions & gaps

- Secrets Manager replica secrets and ECR cross-region replication are listed as follow-ups (each a few lines of Terraform).
- The RPO ≤ 15 min for regional loss depends on the RDS backup replication lag and S3 RTC, both typically minutes. Measure it in the game day.
- DNS records (Route 53 failover policies) live in the DNS/edge repo, outside this repo.
