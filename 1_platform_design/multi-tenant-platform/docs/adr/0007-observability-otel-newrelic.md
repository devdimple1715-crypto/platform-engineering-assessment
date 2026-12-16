# ADR-0007: OpenTelemetry Collector (agent / cluster / gateway) exporting OTLP to New Relic EU

- **Status:** Accepted

## Decision

Three collector tiers:

- **Agent** (DaemonSet): node, pod and container metrics, logs, and local OTLP.
- **Cluster** (singleton): cluster state, events, and Prometheus scrapes.
- **Gateway** (StatefulSet with HPA and a persistent queue): tenant guarantee, PII scrubbing, filtering, tail sampling, DORA derivation and per-tenant routing.

Export is OTLP/gRPC to `otlp.eu01.nr-data.net:4317`, with the `api-key` header read from a Secret.

**Tenant identity** comes from the namespace label (`tenant.id`) via `k8sattributes`, and the gateway guarantees it is present. PCI tenants are routed to a **separate New Relic account** by the routing connector.

## Alternatives considered

| Option | Why not |
|--------|---------|
| New Relic native Kubernetes integration (nri-bundle) | Faster to start, but proprietary agents; no single choke point for tenant tagging, sampling or PII scrubbing; vendor lock-in. |
| Amazon Managed Prometheus + Grafana + OpenSearch | Fully AWS-native, but three backends to correlate, more to operate, and the brief mandates New Relic. |
| Collector-less (SDKs export directly to New Relic) | Every team would handle keys and sampling itself; no tenant guarantee; no persistent buffering. |

## Why

Using OTLP everywhere keeps New Relic replaceable (one exporter), and it makes the gateway the single enforcement point for the data-governance rules (tenant attribution, GDPR scrubbing, cost sampling). The EU endpoint keeps telemetry in the EU.
