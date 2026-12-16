#!/usr/bin/env bash
# Emit CI/CD pipeline telemetry for one GitHub Actions run as OTLP/HTTP JSON.
#   metrics: cicd.pipeline.run.duration, cicd.pipeline.run.queue_time,
#            cicd.pipeline.runs (count, by result), cicd.change.lead_time (main only)
#   log:     one structured "cicd.pipeline.run" record (drives SLOs + ad-hoc NRQL)
# All carry tenant.id so New Relic data is tenant-partitioned like runtime telemetry.
#
# Usage: emit-pipeline-metrics.sh --tenant T --service S --run-id ID --repo org/repo --result success|failure [--dry-run]
# Env:   OTLP_ENDPOINT (default NR EU https://otlp.eu01.nr-data.net:4318)
#        NEW_RELIC_LICENSE_KEY (GitHub secret; never echoed), GH_TOKEN (gh CLI)
set -euo pipefail

OTLP_ENDPOINT="${OTLP_ENDPOINT:-https://otlp.eu01.nr-data.net:4318}"
DRY_RUN=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --tenant) TENANT="$2"; shift 2 ;;
    --service) SERVICE="$2"; shift 2 ;;
    --run-id) RUN_ID="$2"; shift 2 ;;
    --repo) REPO="$2"; shift 2 ;;
    --result) RESULT="$2"; shift 2 ;;
    --dry-run) DRY_RUN=1; shift ;;
    *) echo "unknown arg $1" >&2; exit 2 ;;
  esac
done
: "${TENANT:?}" "${SERVICE:?}" "${RUN_ID:?}" "${REPO:?}" "${RESULT:?}"

to_epoch() { date -u -d "$1" +%s 2>/dev/null || date -u -j -f "%Y-%m-%dT%H:%M:%SZ" "$1" +%s; }

# Timings from the GitHub API: created (queued) -> run_started -> now (finished)
RUN_JSON="$(gh api "repos/${REPO}/actions/runs/${RUN_ID}")"
CREATED=$(to_epoch "$(jq -r .created_at <<<"$RUN_JSON")")
STARTED=$(to_epoch "$(jq -r .run_started_at <<<"$RUN_JSON")")
NOW=$(date -u +%s)
BRANCH=$(jq -r .head_branch <<<"$RUN_JSON")
SHA=$(jq -r .head_sha <<<"$RUN_JSON")
WORKFLOW=$(jq -r .name <<<"$RUN_JSON")
COMMIT_TS=$(to_epoch "$(jq -r .head_commit.timestamp <<<"$RUN_JSON" | sed 's/+00:00$/Z/')")

DURATION=$((NOW - STARTED))
QUEUE=$((STARTED - CREATED))
LEAD=$((NOW - COMMIT_TS))           # commit -> deployed (approximation: pipeline end)
TS_NS="${NOW}000000000"

ATTRS=$(jq -nc --arg t "$TENANT" --arg s "$SERVICE" --arg r "$RESULT" --arg b "$BRANCH" \
  --arg w "$WORKFLOW" --arg repo "$REPO" --arg sha "$SHA" '[
  {key:"tenant.id",value:{stringValue:$t}},
  {key:"service.name",value:{stringValue:$s}},
  {key:"cicd.pipeline.name",value:{stringValue:$w}},
  {key:"cicd.pipeline.result",value:{stringValue:$r}},
  {key:"cicd.provider",value:{stringValue:"github-actions"}},
  {key:"vcs.repository.name",value:{stringValue:$repo}},
  {key:"vcs.ref.head.name",value:{stringValue:$b}},
  {key:"vcs.ref.head.revision",value:{stringValue:$sha}}]')

RESOURCE=$(jq -nc --arg t "$TENANT" '{attributes:[
  {key:"service.name",value:{stringValue:"cicd-pipelines"}},
  {key:"tenant.id",value:{stringValue:$t}}]}')

gauge() { jq -nc --arg n "$1" --arg u "$2" --argjson v "$3" --arg ts "$TS_NS" --argjson a "$ATTRS" \
  '{name:$n,unit:$u,gauge:{dataPoints:[{asDouble:$v,timeUnixNano:$ts,attributes:$a}]}}'; }

METRICS="[$(gauge cicd.pipeline.run.duration s "$DURATION"),$(gauge cicd.pipeline.run.queue_time s "$QUEUE")"
METRICS+=",$(jq -nc --arg ts "$TS_NS" --argjson a "$ATTRS" '{name:"cicd.pipeline.runs",unit:"{run}",
  sum:{aggregationTemporality:1,isMonotonic:true,dataPoints:[{asInt:"1",startTimeUnixNano:$ts,timeUnixNano:$ts,attributes:$a}]}}')"
if [[ "$BRANCH" == "main" && "$RESULT" == "success" ]]; then
  METRICS+=",$(gauge cicd.change.lead_time s "$LEAD")"
fi
METRICS+="]"

METRICS_BODY=$(jq -nc --argjson r "$RESOURCE" --argjson m "$METRICS" \
  '{resourceMetrics:[{resource:$r,scopeMetrics:[{scope:{name:"platform.cicd-emitter"},metrics:$m}]}]}')

LOG_ATTRS=$(jq -c --argjson d "$DURATION" --argjson q "$QUEUE" --argjson l "$LEAD" --arg b "$BRANCH" \
  '. + [{key:"event.name",value:{stringValue:"cicd.pipeline.run"}},
        {key:"cicd.pipeline.run.duration",value:{doubleValue:$d}},
        {key:"cicd.pipeline.run.queue_time",value:{doubleValue:$q}}]
     + (if $b == "main" then [{key:"cicd.change.lead_time",value:{doubleValue:$l}}] else [] end)' <<<"$ATTRS")
LOGS_BODY=$(jq -nc --argjson r "$RESOURCE" --argjson a "$LOG_ATTRS" --arg ts "$TS_NS" --arg body "pipeline ${WORKFLOW} ${RESULT}" \
  '{resourceLogs:[{resource:$r,scopeLogs:[{scope:{name:"platform.cicd-emitter"},logRecords:[{timeUnixNano:$ts,severityText:"INFO",body:{stringValue:$body},attributes:$a}]}]}]}')

post() {
  if [[ $DRY_RUN == 1 ]]; then echo "POST $1"; jq . <<<"$2"; return; fi
  curl -sS --fail --retry 3 -X POST "${OTLP_ENDPOINT}$1" \
    -H "Content-Type: application/json" -H "api-key: ${NEW_RELIC_LICENSE_KEY:?}" \
    --data-binary @- <<<"$2" >/dev/null
}
post /v1/metrics "$METRICS_BODY"
post /v1/logs "$LOGS_BODY"
echo "emitted pipeline telemetry: tenant=${TENANT} result=${RESULT} duration=${DURATION}s queue=${QUEUE}s"
