#!/usr/bin/env bash
# Sprint 6 verification (T233). Runs verify_sprint5.sh first (which runs Sprints 1 to 4), then what
# Sprint 6 built: the signed, read-only correlator, its Secrets, Alertmanager's route to it, the log
# miner, the log-patterns dashboard, monitoring data on its own volumes, and memory under the trigger.
# Two ways to run it, both with the lab up:
#   from the workstation (default): everything below, plus the earlier sprints' purchases;
#   on the lab host as bot with MINI=local: the Jenkins verify stage.
# This sprint's own checks only read: no fault, no alert, and nothing written to the cluster. The
# signature check is a server-side dry run, which creates nothing. No Secret value is printed.
# Data that is missing or can't be read is a FAIL, never a pass.
# Same variables as verify_sprint5.sh, plus ONLY_SPRINT6=1 to skip the earlier sprints (while
# developing). Prod is only ever read.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
INFRA="$(cd "$HERE/../.." && pwd)"
# shellcheck source=/dev/null
if [[ -f "$INFRA/scripts/lab/local.env" ]]; then set -a; . "$INFRA/scripts/lab/local.env"; set +a; fi
MINI="${MINI:-${SV_LAB_SSH:-lab}}"
export MINI
[[ "$MINI" == local ]] && LOCAL=1 || LOCAL=0
CLUSTER=sorted-vintage

pass() { printf '  \033[32mPASS\033[0m %s\n' "$*"; }
fail() { printf '  \033[31mFAIL\033[0m %s\n' "$*"; exit 1; }
skip() { printf '  \033[33mSKIP\033[0m %s\n' "$*"; }
remote() {
  if (( LOCAL )); then bash -c "export PATH=/opt/homebrew/bin:/usr/local/bin:\$PATH; $1"
  else ssh -o BatchMode=yes -o ConnectTimeout=8 "$MINI" "export PATH=/opt/homebrew/bin:/usr/local/bin:\$PATH; $1"; fi
}
k() { remote "kubectl --context kind-$CLUSTER $1"; }
uri() { jq -rn --arg v "$1" '$v|@uri'; }
# Reads through the API server's service proxy, as earlier sprints do.
raw() { k "get --raw '/api/v1/namespaces/monitoring/services/$1/proxy$2'"; }
prom() { raw kube-prometheus-stack-prometheus:9090 "/api/v1/query?query=$(uri "$1")" | jq -r '.data.result[0].value[1] // empty'; }
correlator() { k "get --raw '/api/v1/namespaces/sv-dev/services/correlator:80/proxy$1'"; }

# A pod that meets every other policy, so a dry run is decided by the signature policy alone.
probe_pod() {
  cat <<EOF
apiVersion: v1
kind: Pod
metadata: { name: verify-sprint6-probe, namespace: sv-dev }
spec:
  automountServiceAccountToken: false
  securityContext: { runAsNonRoot: true, runAsUser: 10001, runAsGroup: 10001, seccompProfile: { type: RuntimeDefault } }
  containers:
    - name: app
      image: $1
      securityContext: { allowPrivilegeEscalation: false, readOnlyRootFilesystem: true, capabilities: { drop: ["ALL"] } }
      resources: { requests: { cpu: 10m, memory: 32Mi }, limits: { cpu: 100m, memory: 128Mi } }
EOF
}
admit() { probe_pod "$1" | remote "kubectl --context kind-$CLUSTER apply --dry-run=server -f - 2>&1"; }

if [[ "${ONLY_SPRINT6:-0}" == 1 ]]; then skip "Sprints 1 to 5 (ONLY_SPRINT6)"; else bash "$INFRA/sprints/sprint-5/verify_sprint5.sh"; fi
echo

echo "A signed, read-only correlator (Ticket 6.2, SC-005, SC-007)"
pods="$(k "-n sv-dev get pods -l app.kubernetes.io/name=correlator -o json")" || fail "cannot read the correlator's pods in sv-dev"
[[ "$(jq '.items | length' <<<"$pods")" == 1 ]] || fail "sv-dev has $(jq '.items | length' <<<"$pods") correlator pods, not 1"
jq -e '.items[0] | .status.phase == "Running" and any(.status.conditions[]?; .type == "Ready" and .status == "True")' <<<"$pods" >/dev/null \
  || fail "the correlator pod in sv-dev is not running and ready"
image="$(jq -r '.items[0].spec.containers[] | select(.name == "correlator") | .image' <<<"$pods")"
[[ "$image" == ghcr.io/rclaye/sv-correlator:* ]] || fail "the correlator pod runs an unexpected image: ${image:-none}"
mode="$(k "get imagevalidatingpolicy verify-image-signatures -o 'jsonpath={.spec.validationActions[0]}/{.spec.failurePolicy}'")" \
  || fail "cannot read the policy verify-image-signatures"
[[ "$mode" == Deny/Fail ]] || fail "verify-image-signatures is $mode, not Deny/Fail"
out="$(admit "$image")" || fail "$image, running now, would be refused today: $out"
grep -q "created (server dry run)" <<<"$out" || fail "$image: unexpected answer to the dry run: $out"
pass "correlator runs in sv-dev on ${image##*/}, and its signature passes under Deny (dry run)"

account="$(jq -r '.items[0].spec.serviceAccountName // empty' <<<"$pods")"
[[ "$account" == correlator ]] || fail "the correlator pod uses the ServiceAccount ${account:-default}, not its own"
[[ "$(jq '.items[0].spec.automountServiceAccountToken' <<<"$pods")" == false ]] \
  || fail "the correlator pod does not set automountServiceAccountToken: false"
[[ "$(jq '[.items[0].spec.volumes[]?.projected.sources[]? | select(.serviceAccountToken)] | length' <<<"$pods")" == 0 ]] \
  || fail "the correlator pod mounts a Kubernetes API token"
mounted="$(k "-n sv-dev get serviceaccount correlator -o jsonpath={.automountServiceAccountToken}")" \
  || fail "cannot read the ServiceAccount correlator"
[[ "$mounted" == false ]] || fail "the ServiceAccount correlator does not set automountServiceAccountToken: false"
pass "no Kubernetes API token in the pod (automountServiceAccountToken: false on the pod and its ServiceAccount)"

# Every rule that applies to the account, in every namespace. Kubernetes lets any account ask who it
# is and what it may do; those three "create" rules store nothing and are the only ones allowed. They
# are always there, so an answer without them is not a real answer.
namespaces="$(k "get namespaces -o 'jsonpath={.items[*].metadata.name}'")" || fail "cannot list the namespaces"
n=0
for ns in $namespaces; do
  rules="$(k "auth can-i --list --as=system:serviceaccount:sv-dev:correlator -n $ns")" \
    || fail "cannot list what the correlator's ServiceAccount may do in $ns"
  grep -q '^selfsubjectaccessreviews\.authorization\.k8s\.io .*\[create\]' <<<"$rules" \
    || fail "no usable answer on what the correlator's ServiceAccount may do in $ns"
  writes="$(awk '
    $1 ~ /^selfsubject(accessreviews|rulesreviews)\.authorization\.k8s\.io$/ || $1 == "selfsubjectreviews.authentication.k8s.io" { next }
    /\]/ {
      n = split($0, part, "["); verbs = part[n]; sub(/\].*/, "", verbs)   # the last column
      if ((" " verbs " ") ~ / (create|update|patch|delete|deletecollection|\*) /) print $1 " [" verbs "]"
    }' <<<"$rules")"
  [[ -z "$writes" ]] || fail "the correlator's ServiceAccount can change things in $ns: $(tr '\n' ';' <<<"$writes")"
  n=$(( n + 1 ))
done
(( n > 0 )) || fail "no namespaces to check the correlator's ServiceAccount in"
pass "its ServiceAccount can create, update, patch or delete nothing in any of the $n namespaces"

echo "Secrets and Alertmanager's route (Ticket 6.4, T224, T237)"
# Only the names of keys that hold a value leave kubectl, never a value.
keys() { k "-n $1 get secret $2 -o go-template='{{range \$key, \$value := .data}}{{if \$value}}{{\$key}} {{end}}{{end}}'"; }
for want in "sv-dev|correlator-webhook|token " "monitoring|correlator-webhook|token " "sv-dev|correlator-grafana|password username "; do
  IFS='|' read -r ns name expected <<<"$want"
  found="$(keys "$ns" "$name")" || fail "cannot read Secret $name in $ns (T237)"
  [[ "$found" == "$expected" ]] || fail "Secret $name in $ns has the keys '${found% }', not '${expected% }'"
done
pass "correlator-webhook (sv-dev, monitoring) and correlator-grafana (sv-dev) exist with the right keys"

# The configuration Alertmanager runs with now. Its API hides secrets, the webhook's URL included, so
# the receiver is found by its name.
config="$(raw http:kube-prometheus-stack-alertmanager:9093 /api/v2/status | jq -r '.config.original // empty')" \
  || fail "cannot read Alertmanager's configuration"
[[ -n "$config" ]] || fail "Alertmanager returned no configuration"
receiver="$(awk '
  /^[^ \t#-]/ { section = $1 }
  section == "receivers:" && /^ *- name:/ { name = $3; gsub(/["\047]/, "", name) }
  section == "receivers:" && /^ *(- )?webhook_configs:/ && name ~ /correlator/ && !seen++ { print name }' <<<"$config")"
[[ -n "$receiver" ]] || fail "Alertmanager has no correlator receiver with a webhook"
routes="$(awk -v want="$receiver" '
  /^[^ \t#-]/ { section = $1 }
  section == "route:" && /^ +(- )?receiver:/ { name = $NF; gsub(/["\047]/, "", name); if (name == want) n++ }
  END { print n + 0 }' <<<"$config")"
(( routes > 0 )) || fail "Alertmanager has the receiver $receiver, but no route sends to it"
pass "Alertmanager runs with the receiver $receiver and $routes route(s) to it"

echo "The correlator answers (Tickets 6.3 and 6.4)"
health="$(correlator /healthz | jq -r '.status // empty')" || fail "the correlator's /healthz does not answer 200"
[[ "$health" == ok ]] || fail "the correlator's /healthz says '${health:-nothing}', not ok"
metrics="$(correlator /metrics)" || fail "the correlator's /metrics does not answer"
last="$(awk '$1 == "correlator_miner_last_success_timestamp_seconds" { printf "%.0f", $2 }' <<<"$metrics")"
[[ -n "$last" ]] || fail "the correlator's /metrics has no correlator_miner_last_success_timestamp_seconds"
[[ "$last" != 0 ]] || fail "the log miner has not finished a cycle since the correlator started"
age=$(( $(date +%s) - last ))
(( age > -60 )) || fail "the log miner's last success is $(( -age )) s in the future: check the clocks"
(( age < 900 )) || fail "the log miner's last success was $age s ago, not under 15 minutes"
pass "/healthz is ok, /metrics answers, and the log miner last succeeded $age s ago"

# A status code needs a plain HTTP client, so this one goes through a short port-forward on the lab
# host. No token is sent. The POST has no body, so there is no alert in it whatever the answer is.
# /healthz on the same connection must be 200, which proves a 401 comes from the correlator.
status_codes() {
  remote "bash -s" <<'EOF'
log="$(mktemp)"
kubectl --context kind-sorted-vintage -n sv-dev port-forward --address 127.0.0.1 service/correlator :80 >"$log" 2>&1 &
forward=$!
trap 'kill "$forward" 2>/dev/null; rm -f "$log"' EXIT
port=""
for _ in $(seq 1 50); do
  port="$(sed -n 's/^Forwarding from 127\.0\.0\.1:\([0-9]*\) .*/\1/p' "$log" | head -1)"
  [ -n "$port" ] && break
  sleep 0.2
done
[ -n "$port" ] || exit 1
for route in "GET /healthz" "POST /webhooks/alertmanager" "GET /correlations" "GET /correlations/none" "GET /templates/new"; do
  code="$(curl -s -o /dev/null -m 10 -w '%{http_code}' -X "${route%% *}" "http://127.0.0.1:$port${route#* }")"
  echo "$route ${code:-000}"
done
EOF
}
codes="$(status_codes)" || fail "cannot reach the correlator through a port-forward"
[[ "$(grep -c . <<<"$codes")" == 5 ]] || fail "the correlator's routes were not all asked: ${codes:-no answer}"
while read -r method path code; do
  want=401; [[ "$path" == /healthz ]] && want=200
  [[ "$code" == "$want" ]] || fail "$method $path without a token answers $code, not $want"
done <<<"$codes"
pass "the webhook, /correlations and /templates/new answer 401 without a token"

# Grafana's sidecar writes each dashboard ConfigMap to a file, all in one folder, so a second file of
# the same name would replace this one. The file must hold the dashboard the ConfigMap holds.
label="$(k "-n monitoring get cm sv-dashboard-log-patterns -o jsonpath={.metadata.labels.grafana_dashboard}")" \
  || fail "dashboard ConfigMap sv-dashboard-log-patterns is missing"
[[ "$label" == 1 ]] || fail "ConfigMap sv-dashboard-log-patterns is not labelled grafana_dashboard=1"
uid="$(k "-n monitoring get cm sv-dashboard-log-patterns -o json" | jq -r '.data["log-patterns.json"] // empty | fromjson | .uid // empty')" \
  || fail "cannot read log-patterns.json in ConfigMap sv-dashboard-log-patterns"
[[ -n "$uid" ]] || fail "ConfigMap sv-dashboard-log-patterns has no log-patterns.json with a uid"
loaded="$(k "-n monitoring exec deploy/kube-prometheus-stack-grafana -c grafana-sc-dashboard -- cat /tmp/dashboards/log-patterns.json" | jq -r '.uid // empty')" \
  || fail "Grafana's dashboard folder has no readable log-patterns.json"
[[ "$loaded" == "$uid" ]] || fail "Grafana's log-patterns.json has the uid '${loaded:-none}', not '$uid'"
pass "the log-patterns dashboard is loaded in Grafana's dashboard folder (uid $uid)"

echo "Monitoring data on its own volumes (Ticket 6.1, SC-006, SC-007)"
action="$(k "get validatingpolicies.policies.kyverno.io restrict-host-path-volumes -o 'jsonpath={.spec.validationActions[0]}'")" \
  || fail "cannot read the policy restrict-host-path-volumes"
[[ "$action" == Deny ]] || fail "restrict-host-path-volumes is '$action', not Deny"
pvs="$(k "get pv -o json")" || fail "cannot read the PersistentVolumes"
claims="$(k "-n monitoring get pvc -o json")" || fail "cannot read the claims in monitoring"
components='["alertmanager","grafana","loki","prometheus","tempo"]'
wrong="$(jq -r --argjson components "$components" '
  .items as $pvs | $components[] as $c
  | [$pvs[] | select(.metadata.name == "monitoring-\($c)")][0] as $pv
  | if $pv == null then "monitoring-\($c) is missing"
    elif $pv.status.phase != "Bound" or $pv.spec.claimRef.namespace != "monitoring" then "monitoring-\($c) is not bound in monitoring"
    elif $pv.spec.hostPath.path != "/var/lab-data/monitoring/\($c)" then "monitoring-\($c) is at \($pv.spec.hostPath.path)"
    elif $pv.spec.persistentVolumeReclaimPolicy != "Retain" then "monitoring-\($c) is not Retain"
    else empty end' <<<"$pvs")" || fail "cannot make sense of the PersistentVolumes"
[[ -z "$wrong" ]] || fail "$(tr '\n' ';' <<<"$wrong")"
# The other way round: nothing in monitoring on another volume, and nothing else on this path.
wrong="$(jq -r --argjson components "$components" '
  .items[] | select(.status.phase != "Bound" or (.spec.volumeName as $v | $components | any("monitoring-\(.)" == $v) | not))
  | "claim \(.metadata.name) is \(.status.phase) on \(.spec.volumeName // "no volume")"' <<<"$claims")" || fail "cannot make sense of the claims in monitoring"
[[ -z "$wrong" ]] || fail "in monitoring, $(tr '\n' ';' <<<"$wrong")"
[[ "$(jq '.items | length' <<<"$claims")" == 5 ]] || fail "monitoring has $(jq '.items | length' <<<"$claims") claims, not 5"
wrong="$(jq -r --argjson components "$components" '
  .items[] | select((.spec.hostPath.path // "") | startswith("/var/lab-data/monitoring"))
  | select(.metadata.name as $n | $components | any("monitoring-\(.)" == $n) | not) | .metadata.name' <<<"$pvs")" || fail "cannot make sense of the PersistentVolumes"
[[ -z "$wrong" ]] || fail "volumes outside the allowlist use /var/lab-data/monitoring: $(tr '\n' ' ' <<<"$wrong")"
pass "the five monitoring claims are bound to their Retain volumes at /var/lab-data/monitoring/<component>, and nothing else is"

echo "Memory (checkpoint 5; trigger 10 GiB)"
SUM='sum(container_memory_working_set_bytes{container!="",container!="POD",pod!=""})'
p95="$(prom "quantile_over_time(0.95, ${SUM}[24h:5m])")" || fail "cannot read pod memory from Prometheus"
[[ "$p95" =~ ^[0-9.]+(e\+?[0-9]+)?$ ]] || fail "Prometheus has no pod memory for the last 24 hours (got '${p95:-nothing}')"
gib="$(awk -v b="$p95" 'BEGIN { printf "%.2f", b / 2^30 }')"
awk -v b="$p95" 'BEGIN { exit !(b > 0) }' || fail "pods' 24-hour 95th percentile reads as 0: the data is missing"
awk -v b="$p95" 'BEGIN { exit !(b < 10 * 2^30) }' || fail "pods' 24-hour 95th percentile ${gib} GiB is not under the 10 GiB trigger"
pass "pods' 24-hour 95th percentile ${gib} GiB, under 10"

echo
echo "Sprint 6 verification passed so far."
echo "The rebuild drill (T226) and the Failure Lab scorecard (T231) are recorded apart, not checked here."
