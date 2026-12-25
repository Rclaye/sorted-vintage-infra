# Quickstart: Validate Project 2 End to End

**Feature**: [spec.md](./spec.md) · **Plan**: [plan.md](./plan.md)

This guide proves Project 2 works end to end across live `sv-dev` and offline Failure Lab replay. Commands describe the intended Sprint 6 interface; `sprints/sprint-6/verify_sprint6.sh` automates the read-only checks.

## Prerequisites

- Lab host running Docker Desktop (12 GB cap) with the Project 1 cluster healthy (`verify_sprint5.sh` green).
- SSH alias `lab` configured on the workstation (`ADR-0009`), tunneling HTTPS when viewing Grafana:

```bash
ssh -N -L 8443:127.0.0.1:443 lab
```

- `correlator` deployed to `sv-dev` (signed image, admitted under Kyverno `Deny`) and `monitoring` volumes migrated to `/var/lab-data/monitoring/*` (after the Ticket 6.1 VirtioFS spike passes).
- Python 3.12 environment on the workstation with `services/correlator` dependencies installed (after approval).

## 1. Confirm telemetry survives a rebuild drill (`SC-006`)

Before running the scheduled rebuild drill (following `docs/runbooks/rebuild.md`, rotating backup archives as required), capture a pre-drill continuity marker from Prometheus, Loki, and Tempo (at least 1 hour of prior data present). After `make rebuild` completes via Jenkins with zero manual steps:

```bash
ssh lab 'kubectl --context kind-sorted-vintage -n monitoring get pv,pvc'
```

**Expected**: monitoring PVs are `Bound` to their `/var/lab-data/monitoring/*` host paths, pre-drill series/logs/traces from at least 1 hour before teardown remain queryable in Grafana, and total rebuild time stays under 30 minutes with zero manual copy steps.

## 2. Verify release-tagged log template mining & redaction (`SC-004`)

Deploy a controlled bad release to `sv-dev` via a pull request that emits a new error log message containing a unique order ID and synthetic test value. Wait up to two 5-minute mining cycles (10 minutes max), then port-forward `correlator` locally over SSH and inspect newly flagged templates:

```bash
TOKEN=$(ssh lab 'kubectl --context kind-sorted-vintage -n sv-dev get secret correlator-webhook -o jsonpath={.data.token} | base64 -d')
curl -s -H "Authorization: Bearer $TOKEN" 'http://127.0.0.1:18000/templates/new?env=sv-dev&status=new' | python3 -m json.tool
```

**Expected**: repeated lines collapse into one wildcarded template tagged with the new release, `log_templates_new_total{service,env,level}` increments in Prometheus, the pattern shows on the **Log patterns by release** Grafana dashboard next to the deploy annotation, and the 10-pattern redaction test suite passes with zero leaks:

```bash
pytest services/correlator/tests/test_redact.py
```

## 3. Verify live Alertmanager correlation (`SC-001`)

Allow the controlled fault in step 2 to trigger an SLO burn-rate alert (for example, `CheckoutAvailabilityFastBurn` in `sv-dev`). Measure elapsed time between Alertmanager firing and the correlation verdict arriving:

```bash
curl -s -H "Authorization: Bearer $TOKEN" 'http://127.0.0.1:18000/correlations?env=sv-dev&limit=5' | python3 -m json.tool
```

**Expected**: a `correlated` verdict appears within 30 seconds of alert arrival (`latency_ms` well below 30,000), ranks the bad release #1 with explicit `score_time`, `score_graph`, `score_logs`, and `reasons`, and writes matching structured JSON to Loki plus an annotation on Grafana anchored at `onset_at`. Revert the bad release PR afterward and confirm the alert clears.

## 4. Verify abstention on a non-change fault (`SC-003`)

Stop dev `payments` by the method in plan.md's Complexity Tracking, with no deploy in the lookback window, until `CheckoutAvailabilityFastBurn` fires. Then run a second check with an innocent `orders` deploy about 40 minutes before the fault.

**Expected**: `correlator` records `verdict: "no_correlated_change"` with `top_suspect_service: null` and `top_score` below the frozen abstention threshold (`theta`), never blaming the unrelated deploy.

## 5. Reproduce the frozen Failure Lab scorecard offline (`SC-002`)

From `services/correlator` in `sorted-vintage-app`, with `sorted-vintage-infra` cloned beside it. `HASH` is the `ranker_config_hash` recorded at the freeze in `sprints/sprint-6/evidence.md`; held-out runs are not scored without it:

```bash
python3 -m app.cli score --scenarios ../../../sorted-vintage-infra/sprints/sprint-6/scenarios/held_out --expected-hash HASH --markdown
```

**Expected**: deterministic offline scoring completes in under 5 seconds per scenario and prints the exact `ranker_config_hash`, Top-1/Top-2 accuracy, precision, recall, non-change false-blame count, latency, side-by-side comparison against raw burn-rate alerts and naive *"most recent deploy"*, and every missed scenario matching `sprints/sprint-6/evidence.md`.

## 6. Run automated Sprint 6 verification (`SC-005`, `SC-007`)

From the workstation in `sorted-vintage-infra`:

```bash
bash sprints/sprint-6/verify_sprint6.sh
```

**Expected**: chains `verify_sprint5.sh` first, then confirms `correlator` runs signed under Kyverno `Deny` with `automountServiceAccountToken: false` and zero RBAC write bindings, Alertmanager routing is loaded, monitoring PVs match the allowlist, `correlator` metrics and dashboards exist, and 24-hour p95 pod memory stays under 10 GiB.
