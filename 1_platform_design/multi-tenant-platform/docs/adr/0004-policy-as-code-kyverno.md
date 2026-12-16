# ADR-0004: Kyverno for admission policy, layered on Pod Security Admission "restricted"

- **Status:** Accepted

## Decision

- **PSA `restricted`, enforced** on every tenant namespace through labels. This is the built-in baseline.
- **Kyverno ClusterPolicies, enforced:**
  - images only from the platform ECR; no `:latest`;
  - requests and memory limits required; `app.kubernetes.io/name` and `version` labels required;
  - no host namespaces or hostPath; tenants may only tolerate their own dedicated taint;
  - namespace isolation labels are immutable;
  - cosign signature verification for PCI namespaces;
  - ExternalSecrets must use the namespaced SecretStore.
- A mutating policy stamps `platform.example.io/tenant` onto every Pod from its namespace.
- Rollout: new policies ship in **Audit** in dev and are promoted to **Enforce** after a week with no violations in PolicyReports.

## Alternatives considered

| Option | Why not |
|--------|---------|
| OPA Gatekeeper | Rego is powerful but a steeper learning curve for 250 engineers who will read the policies. Mutation and image verification need extra components. |
| ValidatingAdmissionPolicy (CEL, built-in) | No webhook to operate. **Planned migration path** for simple validations, but it lacks mutation and image verification today. |
| PSA only | Doesn't cover registries, tags, tolerations, labels or signatures. |

## Why

Kyverno policies are YAML that tenants can read, and it supports validate, mutate, generate and verifyImages in one tool. PolicyReports feed the observability stack (metric `kyverno_policy_results`).
