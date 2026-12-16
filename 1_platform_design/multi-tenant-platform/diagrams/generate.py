#!/usr/bin/env python3
"""Render the high-level architecture diagram to PNG.

Requires: graphviz (`dot`) and `pip install diagrams`.
Run:      make diagrams   (or: cd diagrams && python3 generate.py)
"""
import pathlib

from diagrams import Cluster, Diagram, Edge
from diagrams.aws.compute import ECR
from diagrams.aws.database import RDS
from diagrams.aws.general import Users
from diagrams.aws.network import ALB
from diagrams.aws.security import KMS, WAF, SecretsManager
from diagrams.aws.storage import S3
from diagrams.k8s.compute import Deployment, Pod, StatefulSet
from diagrams.onprem.client import Users as Devs
from diagrams.onprem.gitops import ArgoCD
from diagrams.onprem.vcs import Github
from diagrams.onprem.monitoring import Newrelic

OUT = pathlib.Path(__file__).parent
GRAPH = {"fontsize": "20", "pad": "0.4", "splines": "spline", "nodesep": "0.6", "ranksep": "0.9"}
NODE = {"fontsize": "12"}


def render(name, title, build, direction="LR"):
    with Diagram(title, filename=str(OUT / name), outformat="png", show=False,
                 direction=direction, graph_attr=GRAPH, node_attr=NODE):
        build()
    print(f"rendered {name}.png")


# --------------------------------------------------------------------------- 1
def high_level():
    users = Users("End users")
    devs = Devs("250+ engineers\n(20 -> 50+ teams)")
    with Cluster("AWS eu-central-1  (3 AZs)"):
        waf = WAF("AWS WAF")
        alb = ALB("Shared ALB\n(AWS LB Controller)")
        with Cluster("EKS cluster (private API, KMS secrets, Access Entries)"):
            with Cluster("Core MNG (on-demand, tainted)"):
                core = [ArgoCD("ArgoCD\n(sharded)"), Deployment("Karpenter /\nKyverno / ESO"), StatefulSet("OTel gateway")]
            with Cluster("Karpenter NodePools (spot + on-demand)"):
                with Cluster("tenant: payments"):
                    t1 = Pod("apps")
                with Cluster("tenant: checkout"):
                    t2 = Pod("apps")
                with Cluster("tenant: data-science\n(dedicated pool)"):
                    t3 = Pod("jobs")
        rds = RDS("RDS PostgreSQL\nMulti-AZ\n(db per tenant)")
        s3 = S3("S3: artifacts /\ntenant-data / velero")
        ecr = ECR("ECR\n(per-tenant repos)")
        sm = SecretsManager("Secrets Manager\n(tenants/<name>/*)")
        kms = KMS("KMS\n(per domain/tenant)")
    nr = Newrelic("New Relic (EU)")
    gh = Github("GitHub\n(app + GitOps repos)")
    users >> waf >> alb >> [t1, t2]
    devs >> gh >> Edge(label="OIDC CI") >> ecr
    gh >> Edge(label="GitOps pull") >> core[0]
    core[0] >> Edge(style="dashed") >> [t1, t2, t3]
    [t1, t2] >> Edge(label="5432") >> rds
    t1 >> Edge(style="dashed", label="Pod Identity") >> s3
    t2 >> Edge(style="dashed", label="ESO") >> sm
    core[2] >> Edge(label="OTLP") >> nr
    sm - Edge(style="dotted") - kms


if __name__ == "__main__":
    render("01-high-level-architecture", "Multi-tenant platform - high-level architecture", high_level)
