#!/usr/bin/env bash
# Sprint 4 verification (T100, core scope). Runs verify_sprint3.sh first (which runs Sprints 1 and
# 2), then what Sprint 4 built: traffic in dev, logs by order_id, the deploy markers, the trace,
# the dashboard and SLOs, memory under the trigger, and the AI explainer's safety tests and scorecard.
# Two ways to run it, both with the lab up:
#   from the workstation (default): reads, plus the trace test (T084), which buys one item in sv-dev,
#     and the explainer's tests (no lab needed);
#   on the lab host as bot with MINI=local: the Jenkins verify stage. Reads only.
# Same variables as verify_sprint3.sh, plus SKIP_TRACETEST=1 to leave the trace test out.
# Prod is only ever read.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
INFRA="$(cd "$HERE/../.." && pwd)"
if [[ -f "$INFRA/scripts/lab/local.env" ]]; then set -a; . "$INFRA/scripts/lab/local.env"; set +a; fi
MINI="${MINI:-${SV_LAB_SSH:-lab}}"
export MINI
[[ "$MINI" == local ]] && LOCAL=1 || LOCAL=0
SV_ROOT="${SV_ROOT:-$(dirname "$INFRA")}"
APP="${SV_APP:-$SV_ROOT/sorted-vintage-app}"
CLUSTER=sorted-vintage
RUNDIR='$HOME/sv-spikes/verify-sprint3'   # prepared by verify_sprint3.sh in workstation mode

pass() { printf '  \033[32mPASS\033[0m %s\n' "$*"; }
fail() { printf '  \033[31mFAIL\033[0m %s\n' "$*"; exit 1; }
skip() { printf '  \033[33mSKIP\033[0m %s\n' "$*"; }
info() { printf '  \033[36mINFO\033[0m %s\n' "$*"; }
remote() {
  if (( LOCAL )); then bash -c "export PATH=/opt/homebrew/bin:/usr/local/bin:\$PATH; $1"
  else ssh -o BatchMode=yes -o ConnectTimeout=8 "$MINI" "export PATH=/opt/homebrew/bin:/usr/local/bin:\$PATH; $1"; fi
}
k() { remote "kubectl --context kind-$CLUSTER $1"; }
uri() { jq -rn --arg v "$1" '$v|@uri'; }
# Reads through the API server's service proxy, as earlier sprints do: no port-forward needed.
raw() { k "get --raw '/api/v1/namespaces/monitoring/services/$1/proxy$2'"; }
prom() { raw kube-prometheus-stack-prometheus:9090 "/api/v1/query?query=$(uri "$1")" | jq -r '.data.result[0].value[1] // empty'; }
loki_count() { raw loki:3100 "/loki/api/v1/query?query=$(uri "$1")" | jq -r '[.data.result[].value[1] | tonumber] | add // 0'; }
ready() { k "-n $1 get $2 -o jsonpath={.status.readyReplicas}/{.spec.replicas}"; }
pct() { awk -v v="$1" 'BEGIN { printf "%.4f%%", v * 100 }'; }

CHECKOUT='namespace="sv-dev", service="bff", method="POST", route="/checkout/{listing_id}"'
# SC-002 is about the traffic generator's rate, so it is read before Sprint 3's checks add a scripted
# purchase and T058's 1,000 simultaneous checkouts: the BFF's checkout p95 over the last hour.
p95c="$(prom "histogram_quantile(0.95, sum by (le) (rate(http_server_request_duration_seconds_bucket{$CHECKOUT}[1h])))")"

bash "$INFRA/sprints/sprint-3/verify_sprint3.sh"
echo

echo "Traffic (Ticket 4.2, T088-T091)"
[[ "$(ready sv-dev deploy/traffic)" == 1/1 ]] && pass "sv-dev traffic generator 1/1 ready" \
  || fail "sv-dev traffic generator is not ready"
[[ "$(k "-n sv-prod get deploy traffic -o jsonpath={.spec.replicas}")" == 0 ]] \
  && pass "sv-prod sends no traffic (0 replicas)" || fail "sv-prod traffic is not at 0 replicas"
checkouts="$(prom "sum(increase(http_server_request_duration_seconds_count{$CHECKOUT}[1h]))")"
awk -v n="${checkouts:-0}" 'BEGIN { exit !(n >= 1) }' \
  && pass "$(printf '%.0f' "$checkouts") checkouts through the BFF in the last hour" \
  || fail "no checkouts through the BFF in the last hour: is the generator buying?"

echo "Memory (checkpoints 2 and 3; trigger 10 GiB)"
p95="$(prom 'quantile_over_time(0.95, sum(container_memory_working_set_bytes{container!="",container!="POD",pod!=""})[24h:5m])')"
gib="$(awk -v b="$p95" 'BEGIN { printf "%.2f", b / 2^30 }')"
awk -v g="$gib" 'BEGIN { exit !(g < 10) }' && pass "pods' 24-hour 95th percentile ${gib} GiB, under 10" \
  || fail "pods' 24-hour 95th percentile ${gib} GiB is over the 10 GiB trigger"

echo "Logs (Ticket 4.3, T125)"
[[ "$(ready monitoring deploy/alloy)" == 1/1 ]] && pass "Alloy 1/1 ready" || fail "Alloy is not ready"
[[ "$(ready monitoring statefulset/loki)" == 1/1 ]] && pass "Loki 1/1 ready" || fail "Loki is not ready"
now="$(date +%s)"
# The newest order paid more than 2 minutes ago, so all five services have logged it.
order="$(raw loki:3100 "/loki/api/v1/query_range?query=$(uri '{namespace="sv-dev", service="orders"} |= "order closed" |= "\"status\": \"paid\""')&start=$(( now - 7200 ))000000000&end=$(( now - 120 ))000000000&limit=1&direction=backward" \
  | jq -r '[.data.result[].values[][1] | fromjson | .order_id] | first // empty')"
[[ -n "$order" ]] || fail "no paid order in sv-dev in the last 2 hours to follow"
services="$(raw loki:3100 "/loki/api/v1/query?query=$(uri "sum by (service) (count_over_time({namespace=\"sv-dev\"} | order_id=\"$order\" [3h]))")" \
  | jq -r '[.data.result[].metric.service] | sort | join(" ")')"
[[ "$services" == "bff listings notifications orders payments" ]] \
  && pass "paid order ${order:0:8}… found by order_id in all five services (SC-005, logs)" \
  || fail "order $order found only in: ${services:-none}"
raw_secrets="$(loki_count 'sum(count_over_time({namespace=~".+"} |~ "whsec_[A-Za-z0-9]{6,}|(sk|rk)_(test|live)_[A-Za-z0-9]{6,}" !~ "REDACTED" [24h]))')"
[[ "$raw_secrets" == 0 ]] && pass "no unredacted Stripe secret in Loki in 24 hours" \
  || fail "$raw_secrets log lines in 24 hours hold an unredacted Stripe secret"
health="$(loki_count 'sum(count_over_time({namespace="sv-dev"} |~ "\"route\": \"/(healthz|metrics)\"" [24h]))')"
[[ "$health" == 0 ]] && pass "no /healthz or /metrics lines shipped in 24 hours" \
  || fail "$health /healthz or /metrics lines reached Loki in 24 hours"

echo "Follow one purchase (Ticket 4.4, T084-T087, T114, T123)"
[[ "$(ready argocd deploy/argocd-notifications-controller)" == 1/1 ]] \
  && pass "Argo CD notifications controller 1/1 ready (T114)" || fail "the notifications controller is not ready"
deploys="$(loki_count 'sum(count_over_time({service="argocd-notifications"} | json | app!="" [7d]))')"
[[ "$deploys" -ge 1 ]] && pass "$deploys deploy events with their app in Loki in 7 days (T086)" \
  || fail "no deploy events in Loki in 7 days"
trace="$(raw tempo:3200 "/api/search?q=$(uri "{ span.order_id = \"$order\" }")&start=$(( now - 10800 ))&end=$now&limit=5" \
  | jq -r '[.traces[] | select(.rootServiceName == "bff" and (.rootTraceName | startswith("POST /checkout")))][0].traceID // empty')"
[[ -n "$trace" ]] || fail "no checkout trace from the BFF for order $order"
traced="$(raw tempo:3200 "/api/traces/$trace" \
  | jq -r '[.. | objects | select(.key? == "service.name") | .value.stringValue] | unique | join(" ")')"
for s in bff listings orders payments notifications; do
  grep -qw "$s" <<<"$traced" || fail "trace ${trace:0:12} has no $s span (has: $traced)"
done
pass "order ${order:0:8}… is one trace across all five services (SC-005, traces)"
ds="$(k "-n monitoring get cm kube-prometheus-stack-grafana-datasource -o jsonpath={.data}")"
grep -q derivedFields <<<"$ds" && grep -q tracesToLogsV2 <<<"$ds" \
  && pass "Grafana links logs to traces and traces to logs (T085)" || fail "Grafana's log and trace links are missing"
[[ "$(k "-n monitoring get cm sv-dashboard-checkout -o jsonpath={.metadata.labels.grafana_dashboard}")" == 1 ]] \
  && pass "checkout-path dashboard provisioned (T087)" || fail "the checkout dashboard ConfigMap is missing"
awk -v s="${p95c:-99}" 'BEGIN { exit !(s < 2) }' \
  && pass "checkout p95 $(printf '%.2f' "$p95c") s over the hour before this run, under 2 s (SC-002, traffic generator's rate)" \
  || fail "checkout p95 over the hour before this run is ${p95c:-unknown} s, not under 2 s (SC-002)"
# The SLOs (docs/slo.md) are reported, not enforced: an objective can be missed for a week.
for slo in "browse availability|99.9|1 - (sum(increase(http_server_request_duration_seconds_count{namespace=\"sv-dev\",service=\"bff\",method=\"GET\",route=~\"/|/search|/items/.+\",status=~\"5..\"}[7d])) or vector(0)) / sum(increase(http_server_request_duration_seconds_count{namespace=\"sv-dev\",service=\"bff\",method=\"GET\",route=~\"/|/search|/items/.+\"}[7d]))" \
           "checkout availability|99|1 - (sum(increase(http_server_request_duration_seconds_count{$CHECKOUT,status=~\"5..\"}[7d])) or vector(0)) / sum(increase(http_server_request_duration_seconds_count{$CHECKOUT}[7d]))"; do
  IFS='|' read -r name objective query <<<"$slo"
  info "SLO $name over 7 days: $(pct "$(prom "$query")") (objective $objective%; docs/slo.md)"
done
if (( LOCAL )) || [[ "${SKIP_TRACETEST:-0}" == 1 ]]; then
  skip "trace test, one purchase traced end to end (workstation only: it buys in sv-dev; SKIP_TRACETEST)"
else
  out="$(remote "cd $RUNDIR && make -s test-trace ENV=dev PYTHON=.venv/bin/python" 2>&1)" \
    || { printf '%s\n' "$out" | tail -20; fail "the trace test failed (above)"; }
  pass "trace test: a new purchase is one trace across every service (T084)"
fi

echo "AI incident explainer (Ticket 4.8, T126)"
evidence="$INFRA/sprints/sprint-4/evidence.md"
grep -q "0 right, 4 partly right, 1 wrong" "$evidence" && grep -q "2 right, 3 partly right, 0 wrong" "$evidence" \
  && pass "scorecard published for the 5 labelled incidents, misses included (evidence.md)" \
  || fail "the explainer's scorecard is missing from $evidence"
if (( LOCAL )); then
  skip "explainer tests: redaction and read-only (workstation only: it runs beside the local model)"
else
  [[ -d "$APP/tools/explainer" ]] || fail "no tools/explainer in the app clone at $APP (update it to main)"
  out="$(cd "$APP/tools/explainer" && python3 -m unittest 2>&1)" \
    || { printf '%s\n' "$out" | tail -20; fail "the explainer's tests failed (above)"; }
  pass "explainer: no planted secret reaches a prompt or saved file, and it only reads ($(grep -o 'Ran [0-9]* tests' <<<"$out"))"
fi

echo
echo "Sprint 4 verification passed."
echo "Timed and manual checks (rebuild drill, restart, memory, the scored incidents) are in docs/verification-log.md and sprints/sprint-4/evidence.md."
