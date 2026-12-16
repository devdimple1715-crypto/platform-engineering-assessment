# ADR-0005: Amazon VPC CNI (prefix delegation, custom networking, network-policy agent)

- **Status:** Accepted

## Decision

- **VPC CNI** as a managed add-on:
  - `ENABLE_PREFIX_DELEGATION=true`: /28 prefixes per ENI slot, for much higher pod density;
  - **custom networking**: pods draw IPs from a **secondary 100.64.0.0/16** (three /18s, about 49k pod IPs), so the routable 10.0.0.0/16 is kept for nodes, load balancers and endpoints;
  - `enableNetworkPolicy=true`: Kubernetes NetworkPolicy enforced by the eBPF node agent.
- Subnets: public /24 (ALB, NAT), private /20 (nodes), pods /18, intra /24 (EKS control-plane ENIs, no internet), database /24 (no internet).
- **NAT gateway per AZ** in prod (no cross-AZ dependency for egress); a single NAT in dev.
- **VPC endpoints:** S3 (gateway, free), plus ECR api/dkr, STS, Secrets Manager, Logs, Monitoring, EC2, ELB, SQS, EKS, EKS-auth and KMS as interface endpoints. Image pulls and AWS API calls never cross NAT.

## Alternatives considered

| Option | Trade-off |
|--------|-----------|
| **Cilium** (chaining or ENI mode) | L7 policy, Hubble flow visibility, FQDN egress policies, better at very high policy counts. Costs another critical data-plane component to operate. **Candidate when we need FQDN-based egress** (today: CIDR allow-lists per tenant). |
| IPv6 cluster | Solves IP exhaustion completely, but some tenant dependencies are not IPv6-ready yet. Revisit for cell 2. |
| Calico | Similar to Cilium without its eBPF observability benefits. |
| Single NAT in prod | Saves about 65 USD/month, but a single-AZ failure breaks egress for the whole cluster. Not worth it in prod. |

## Why

It is AWS-native and supported, with no overlay: pods are first-class VPC citizens, so security groups and flow logs see real pod IPs. Prefix delegation plus the secondary CIDR removes the most common EKS scaling wall (IP exhaustion) before we hit 50 teams.
