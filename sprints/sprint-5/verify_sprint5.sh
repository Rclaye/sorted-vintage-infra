#!/usr/bin/env bash
# Sprint 5 verification. Runs verify_sprint4.sh first (which runs Sprints 1 to 3), then what Sprint 5
# built: signed images refused or admitted at the door, prod-gate's rendered check, the platform and
# SLO alerts, the RED dashboards, Tempo's headroom, the service template, and SC-002 and SC-007.
# Two ways to run it, both with the lab up:
#   from the workstation (default): everything below, plus the earlier sprints' purchases;
#   on the lab host as bot with MINI=local: the Jenkins verify stage. Reads only, apart from
#     server-side dry runs, which create nothing.
# Same variables as verify_sprint4.sh, plus ONLY_SPRINT5=1 to skip the earlier sprints (while
# developing). Prod is only ever read.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
INFRA="$(cd "$HERE/../.." && pwd)"
if [[ -f "$INFRA/scripts/lab/local.env" ]]; then set -a; . "$INFRA/scripts/lab/local.env"; set +a; fi
MINI="${MINI:-${SV_LAB_SSH:-lab}}"
export MINI
[[ "$MINI" == local ]] && LOCAL=1 || LOCAL=0
SV_ROOT="${SV_ROOT:-$(dirname "$INFRA")}"
APP="${SV_APP:-$SV_ROOT/sorted-vintage-app}"
GITOPS="${SV_GITOPS:-$SV_ROOT/sorted-vintage-gitops}"
CLUSTER=sorted-vintage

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
ready() { k "-n $1 get $2 -o jsonpath={.status.readyReplicas}/{.spec.replicas}"; }

# A pod that meets every other policy, so a dry run is decided by the signature policy alone.
probe_pod() {
  cat <<EOF
apiVersion: v1
kind: Pod
metadata: { name: verify-sprint5-probe, namespace: sv-dev }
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

# SC-002 is about the traffic generator's rate, so it is read before the earlier sprints' checks
# add scripted purchases and T058's 1,000 simultaneous checkouts: the 4 hours before this run.
# The histograms have no 2 s bucket (docs/slo.md), so this counts checkouts within 1 s.
CHECKOUT='namespace="sv-dev", service="bff", method="POST", route="/checkout/{listing_id}"'
ORDERPAGE='namespace="sv-dev", service="bff", method="GET", route="/orders/{order_id}"'
within() { prom "sum(increase(http_server_request_duration_seconds_bucket{$1, le=\"$2\"}[4h])) / sum(increase(http_server_request_duration_seconds_count{$1}[4h]))"; }
c1="$(within "$CHECKOUT" 1.0)"; o1="$(within "$ORDERPAGE" 1.0)"
cn="$(prom "sum(increase(http_server_request_duration_seconds_count{$CHECKOUT}[4h]))")"

if [[ "${ONLY_SPRINT5:-0}" == 1 ]]; then skip "Sprints 1 to 4 (ONLY_SPRINT5)"; else bash "$INFRA/sprints/sprint-4/verify_sprint4.sh"; fi
echo

echo "Signed all the way to prod (Ticket 5.1, T122)"
mode="$(k "get imagevalidatingpolicy verify-image-signatures -o 'jsonpath={.spec.validationActions[0]}/{.spec.failurePolicy}'")"
if [[ "$mode" == Deny/Fail ]]; then
  pass "verify-image-signatures refuses unsigned app images and fails closed (Deny, failurePolicy Fail)"
  # A build from before signing (prod's Orders until its next promotion): it can never gain a signature.
  out="$(admit ghcr.io/rclaye/sv-orders:bbf86824146b6c2568445cf5e36d3a891192dfbc)" || true
  grep -q "not signed by the app repo's build workflow on main" <<<"$out" \
    && pass "an unsigned app image is refused at admission in sv-dev (dry run)" \
    || fail "an unsigned app image was not refused: $out"
  images="$(k "get pods -n sv-dev -o 'jsonpath={.items[*].spec.containers[*].image}'"; echo; k "get pods -n sv-prod -o 'jsonpath={.items[*].spec.containers[*].image}'")"
  images="$(tr ' ' '\n' <<<"$images" | grep '^ghcr.io/rclaye/' | grep -v '^ghcr.io/rclaye/stripe-cli' | sort -u)"
  n=0
  while read -r image; do
    [[ -n "$image" ]] || continue
    out="$(admit "$image")" || fail "$image, running now, would be refused today: $out"
    grep -q "created (server dry run)" <<<"$out" || fail "$image: unexpected answer: $out"
    n=$(( n + 1 ))
  done <<<"$images"
  pass "all $n app images running in sv-dev and sv-prod pass the signature check today (dry runs)"
else
  skip "verify-image-signatures is $mode, not Deny/Fail: the Deny checks run once it is switched"
fi
# prod-gate (gitops #118): three merged pull requests with known answers, rendered at their parent and themselves.
if [[ -d "$GITOPS/.git" ]]; then repo="$GITOPS"; else
  repo="$(mktemp -d)/gitops"; git clone --quiet https://github.com/Rclaye/sorted-vintage-gitops.git "$repo"; fi
git -C "$repo" fetch --quiet origin main
changes() { (cd "$repo" && KUSTOMIZE="${KUSTOMIZE:-kubectl kustomize}" scripts/prod-changes.sh "$1~1" "$1" | tr '\n' ' ' | sed 's/ $//'); }
sha() { git -C "$repo" log origin/main --format=%h --grep="(#$1)\$" -1; }
[[ -z "$(changes "$(sha 122)")" ]] || fail "prod-gate: a dev-only deploy (#122) reads as a prod change"
[[ "$(changes "$(sha 117)")" == services/payments/overlays/prod ]] || fail "prod-gate: the Payments promotion (#117) is not seen as a prod change"
[[ "$(changes "$(sha 79)")" == "services/notifications/overlays/prod services/orders/overlays/prod" ]] \
  || fail "prod-gate: a shared base/ change (#79) is not seen in the prod overlays it reaches"
pass "prod-gate sees prod changes by rendering: dev-only #122 none, promotion #117, base/ change #79 (gitops #118)"

echo "A lab that tells us (Ticket 5.2)"
rules="$(raw kube-prometheus-stack-prometheus:9090 /api/v1/rules)"
[[ "$(jq -r '[.data.groups[].rules[] | select(.name == "PlatformPodRestarting" and .health == "ok")] | length' <<<"$rules")" == 1 ]] \
  && pass "PlatformPodRestarting is loaded and healthy (gitops #119)" || fail "the platform restart alert is not loaded"
[[ "$(jq -r '[.data.groups[].rules[] | select(.name == "NodeClockNotSynchronising")] | length' <<<"$rules")" == 0 ]] \
  && pass "NodeClockNotSynchronising is off (gitops #120)" || fail "NodeClockNotSynchronising is back"
limit="$(k "-n monitoring get statefulset tempo -o 'jsonpath={.spec.template.spec.containers[0].resources.limits.memory}'")"
[[ "$limit" == 1280Mi ]] && pass "Tempo's memory limit is 1280Mi (gitops #121)" || fail "Tempo's memory limit is $limit, not 1280Mi"
restarts="$(prom 'sum(changes(kube_pod_container_status_restarts_total{namespace="monitoring", pod=~"tempo-.*"}[24h]))')"
[[ "${restarts:-0}" == 0 ]] && pass "Tempo has not restarted in 24 hours" || fail "Tempo restarted ${restarts} times in 24 hours"
firing="$(k "get --raw '/api/v1/namespaces/monitoring/services/http:kube-prometheus-stack-alertmanager:9093/proxy/api/v2/alerts?active=true'" \
  | jq -r '[.[].labels | select(.severity == "warning" or .severity == "critical") | .alertname] | unique | join(", ")')"
# Info-severity alerts (CPUThrottlingHigh on the Barman sidecar's bursts) are background notes, not pages.
info "warning or critical alerts firing now: ${firing:-none}"

echo "Alerts that find problems (Ticket 5.3, T087, T123)"
[[ "$(jq -r '[.data.groups[] | select(.name == "slo-ratios" or .name == "slo-burn") | .rules[] | select(.health == "ok")] | length' <<<"$rules")" == 24 ]] \
  && pass "16 SLO recording rules and 8 burn-rate alerts loaded and healthy (gitops #123)" \
  || fail "the SLO rules are not all loaded and healthy"
burning="$(jq -r '[.data.groups[] | select(.name == "slo-burn") | .rules[] | select(.state == "firing") | .name] | join(", ")' <<<"$rules")"
info "burn-rate alerts firing now: ${burning:-none}"
for d in checkout red-bff red-listings red-orders red-payments red-notifications; do
  [[ "$(k "-n monitoring get cm sv-dashboard-$d -o jsonpath={.metadata.labels.grafana_dashboard}")" == 1 ]] \
    || fail "dashboard ConfigMap sv-dashboard-$d is missing"
done
pass "the checkout-path dashboard and five RED dashboards are provisioned (gitops #126)"

echo "A new service from the template (Ticket 5.4, T092)"
if (( LOCAL )); then
  skip "service-gitops template (workstation only: it reads the app clone)"
else
  [[ -f "$APP/templates/service-gitops/copier.yml" && -f "$APP/templates/service-gitops/template/overlays/dev/red-dashboard.json.jinja" ]] \
    && pass "templates/service-gitops generates a service's gitops folder and RED dashboard (app #41)" \
    || fail "no templates/service-gitops in the app clone at $APP (update it to main)"
fi

echo "Success criteria (Ticket 5.5)"
awk -v a="${c1:-0}" -v b="${o1:-0}" 'BEGIN { exit !(a >= 0.95 && b >= 0.95) }' \
  && pass "SC-002: $(printf '%.0f' "${cn:-0}") checkouts in the 4 hours before this run, $(awk -v a="$c1" 'BEGIN { printf "%.1f", a * 100 }')% within 1 s; order pages $(awk -v b="$o1" 'BEGIN { printf "%.1f", b * 100 }')% within 1 s" \
  || fail "SC-002: checkouts within 1 s ${c1:-unknown}, order pages ${o1:-unknown}, over the 4 hours before this run"
mail="$(k "get --raw '/api/v1/namespaces/sv-dev/services/mailpit:8025/proxy/dev/api/v1/messages?limit=1'" | jq -r '.total // empty')"
[[ -n "$mail" ]] && pass "Mailpit's API answers under /dev/ ($mail messages in sv-dev)" || fail "Mailpit's API does not answer under /dev/"
evidence="$INFRA/sprints/sprint-5/evidence.md"
grep -q "Every queued email was delivered within 2 s" "$evidence" \
  && pass "SC-007's outage drill and its result are recorded (evidence.md, T096)" \
  || fail "SC-007's result is missing from $evidence"

echo
echo "Sprint 5 verification passed so far."
echo "Timed drills (burn-rate alerts, SC-007) are in docs/verification-log.md and sprints/sprint-5/evidence.md."
