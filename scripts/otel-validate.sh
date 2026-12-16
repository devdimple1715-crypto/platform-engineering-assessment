#!/usr/bin/env bash
# Validate OTel collector configs with `otelcol-contrib validate`.
# Uses a local binary if present, else the pinned Docker image. Dummy env values are
# injected only so ${env:...} placeholders resolve - nothing connects anywhere.
#
# Offline-validation adjustments (applied to a temp copy, never to the real files):
#   * file_storage dirs -> temp dir
#   * k8s receivers auth_type serviceAccount -> none (no SA token outside a cluster)
#   * k8sobjects receiver removed (it performs live API discovery during validation)
#   * hostmetrics.root_path removed on non-Linux hosts (Linux-only option)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIR="$ROOT/3_observability/otel-newrelic/collector"
IMAGE="otel/opentelemetry-collector-contrib:0.120.0"
export MY_POD_IP=127.0.0.1 K8S_NODE_NAME=node CLUSTER_NAME=validate DEPLOY_ENV=ci \
       NEW_RELIC_LICENSE_KEY=dummy NEW_RELIC_LICENSE_KEY_PCI=dummy \
       KUBERNETES_SERVICE_HOST=127.0.0.1 KUBERNETES_SERVICE_PORT=443
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT

USE_LOCAL=0; command -v otelcol-contrib >/dev/null && USE_LOCAL=1
STRIP_ROOT_PATH=0; [[ "$(uname)" != "Linux" && $USE_LOCAL == 1 ]] && STRIP_ROOT_PATH=1

for f in "$DIR"/*.yaml; do
  out="$TMP/$(basename "$f")"
  python3 - "$f" "$out" "$TMP" "$STRIP_ROOT_PATH" <<'PY'
import re, sys
src, dst, tmp, strip_root = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4] == "1"
s = open(src).read()
s = s.replace("/var/lib/otelcol/", tmp + "/")
s = s.replace("auth_type: serviceAccount", "auth_type: none")
# drop the k8sobjects receiver block and its pipeline references
s = re.sub(r"\n  k8sobjects:\n(?:    .*\n|\n)*?(?=\n  \S|\n\S)", "\n", s)
s = re.sub(r"receivers: \[k8sobjects\]", "receivers: [nop]", s)
if "receivers: [nop]" in s:
    s = s.replace("\nreceivers:\n", "\nreceivers:\n  nop: {}\n", 1)
if strip_root:
    s = re.sub(r"\n\s*root_path:.*", "", s)
open(dst, "w").write(s)
PY
  echo "==> $(basename "$f")"
  if [[ $USE_LOCAL == 1 ]]; then
    otelcol-contrib validate --config="$out"
  else
    # run as the calling user so the container can read the private mktemp dir
    docker run --rm --user "$(id -u):$(id -g)" -v "$TMP:$TMP" -e MY_POD_IP -e K8S_NODE_NAME -e CLUSTER_NAME -e DEPLOY_ENV \
      -e NEW_RELIC_LICENSE_KEY -e NEW_RELIC_LICENSE_KEY_PCI -e KUBERNETES_SERVICE_HOST -e KUBERNETES_SERVICE_PORT \
      "$IMAGE" validate --config="$out"
  fi
  echo "    OK"
done
