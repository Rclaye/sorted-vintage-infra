# Implementation Plan: Change Correlation and Release Log Intelligence

**Branch**: `002-change-correlation` | **Date**: 2026-12-20 | **Spec**: [spec.md](./spec.md)
**Input**: Feature specification from `specs/002-change-correlation/spec.md`

## Summary

Build Project 2 of the Sorted Vintage program across the existing three repositories: (1) scaffold an in-cluster, read-only FastAPI service (`correlator`) on Project 1's golden path in `sv-dev` that consumes Alertmanager webhooks, runs a 5-minute Drain3 log-template mining loop tagging new/spiking redacted error patterns per release (absorbing `T124`), ranks recent Argo CD deploys and config syncs deterministically using symptom onset timing, service-dependency topology, and log novelty, and emits verdicts to Loki, Grafana annotations, and Prometheus metrics (plus an identical offline replay CLI); (2) move observability volumes (`prometheus`, `alertmanager`, `loki`, `tempo`, and `grafana` conditional on spike) onto static host-backed PersistentVolumes under `/var/lab-data/monitoring/*` so telemetry survives rebuild drills; and (3) evaluate the frozen ranker honestly against $\ge 8$ held-out labeled Failure Lab scenarios versus raw SLO alerts and the naive *"most recent deploy"* baseline.

## Technical Context

**Language/Version**: Python 3.12 (service + offline CLI + evaluation harness); YAML/Kustomize/Helm values; PromQL/LogQL; Bash (`verify_sprint6.sh`)
**Primary Dependencies**: FastAPI, Uvicorn, httpx (read-only HTTP client), SQLite 3 (stdlib WAL mode), OpenTelemetry SDK, Prometheus client, `drain3` (Apache 2.0, pinned release $\ge 2$ weeks old; ask before installing), Grafana dashboards-as-code (Python generator matching `checkout.py`)
**Storage**:
- `correlator` state: 256 MiB PVC on Kind's default `local-path` StorageClass (SQLite WAL; single replica, `Recreate` strategy), in the dev overlay only until prod is promoted
- Observability persistence: static `Retain` PersistentVolumes under `/var/lab-data/monitoring/*` via Kind's existing `~/sv-data` `extraMount` (gated by Ticket 6.1 VirtioFS spike; fallback keeps Grafana on `local-path` if SQLite `flock` fails)
**Testing**: `pytest` + `httpx` (unit, redaction 10-pattern test, contract tests, deterministic replay tests), Kyverno CI/admission tests (`scripts/policy-check.sh`), live `sv-dev` Failure Lab evaluation suite (tuning + held-out sets), `sprints/sprint-6/verify_sprint6.sh` (chains `verify_sprint5.sh`)
**Target Platform**: single-node Kind on Docker Desktop on one 16 GB arm64 lab host (`linux/arm64` signed images), 12 GB container cap; offline CLI runs on the workstation or lab host
**Project Type**: Multi-service platform extension + CLI evaluation harness across `sorted-vintage-infra`, `sorted-vintage-gitops`, and `sorted-vintage-app`
**Performance Goals**: `< 30 s` live verdict latency from Alertmanager webhook arrival (`SC-001`); `< 5 s` per scenario in offline replay; `< 10 min` new-template detection latency (`SC-004`); `< 30 min` full rebuild with telemetry retained (`SC-006`)
**Constraints**: $0 recurring cost; no LLM in Project 2; strictly read-only toward cluster state and workloads (`automountServiceAccountToken: false`); pods 24h p95 under `10.0 GiB` trigger; no real machine/account names in Git (`ADR-0009`)
**Scale/Scope**: 1 replica `correlator` in `sv-dev` (0 in `sv-prod`); ~5 services per environment; 90-minute correlation lookback window; 5-minute Drain3 polling cadence; 3 tuning + $\ge 8$ held-out Failure Lab scenarios

### Key design decisions

| Decision | Choice | Why |
| --- | --- | --- |
| Runtime & delivery | `correlator` FastAPI service in `sv-dev` scaffolded from `templates/service-fastapi` + `templates/service-gitops` (`prod` at 0 replicas) | Receives Alertmanager webhooks live; inherits signing, SBOM, Kyverno `Deny`, SonarQube Cloud, RED dashboard ([research R1](./research.md#r1-service-placement-and-paved-road-compliance)) |
| Log intelligence (`T124`) | 5-minute background Drain3 loop inside `correlator` sharing one 256 MiB SQLite PVC | Direct `/metrics` scrape (no Pushgateway), no CronJob memory spike, zero dual-writer contention ([research R2](./research.md#r2-unified-fastapi-service-with-5-minute-drain3-loop-vs-standalone-cronjob-t124)) |
| Ranking algorithm | Deterministic weighted sum: time proximity (`0.35`) + graph/symptom alignment (`0.35`) + log novelty (`0.30`); abstention threshold $\theta$ (initial `0.40`) | Explainable, reproducible, fast; keeps LLM root-cause synthesis for Project 4 ([research R3](./research.md#r3-deterministic-ranking-model-symptom-onset-detection-and-service-graph)) |
| Symptom onset `t0` | Earliest sustained $1\times$ budget burn crossing on `slo:<sli>:bad_ratio_rate5m` over `[startsAt - 90m, startsAt]` | Removes 5–24 min burn-rate alert lag so later benign deploys do not outrank earlier culprits |
| Topology source | Tempo `traces_service_graph_request_total` merged with static browse/checkout dependency map | Adapts dynamically while staying resilient on cold starts or if metrics-generator stays off for memory |
| Change feed | Existing `argocd-notifications` Loki stream classified into `image_deploy`, `config_sync`, `rollback` | Zero GitHub/cluster tokens needed in-cluster ([research R4](./research.md#r4-change-event-classification-without-cluster-or-github-api-tokens)) |
| Redaction | Reuse/port 10-pattern redactor from `tools/explainer` before Drain3 mining and persistence | Prevents secret/PII leakage (`SC-004`) with identical test coverage across tools |
| Telemetry persistence | Static `Retain` PVs under `/var/lab-data/monitoring/*` (existing `~/sv-data` Kind `extraMount`), spiked on VirtioFS first | Preserves Prometheus/Loki/Tempo baselines across rebuild drills with zero Kind node recreation ([research R5](./research.md#r5-persistent-observability-storage-across-rebuild-drills-varlab-datamonitoring)) |
| Evaluation protocol | 3 tuning runs → freeze weights & SHA256 → $\ge 8$ pre-registered held-out Failure Lab runs in `sv-dev` vs 2 baselines | Enforces Constitution Principle IV honestly with exact fractions and misses published ([research R6](./research.md#r6-failure-lab-evaluation-protocol-and-freeze-discipline-constitution-principle-iv)) |

### Memory budget (Checkpoint 5 projection)

| Component | Baseline (Sprint 5) | Project 2 Change | Projected |
| --- | --- | --- | --- |
| Existing platform & `sv-dev`/`sv-prod` pods (24h p95) | 9.14 GiB | — | 9.14 GiB |
| `correlator` (1 replica `sv-dev`, 256 MiB limit, SQLite in-process Drain3) | — | +0.09–0.12 GiB | +0.10 GiB |
| Tempo `metricsGenerator` (`service_graphs`, optional pending spike) | — | +0.00–0.15 GiB | +0.05–0.15 GiB |
| **Total (24h p95 vs 10.0 GiB trigger)** | **9.14 GiB** | **+0.10–0.27 GiB** | **~9.25–9.40 GiB** |

If Checkpoint 5 pushes 24h p95 over `10.0 GiB`, disable Tempo's `metricsGenerator` first (static fallback graph remains active), then trim Drain3 cluster cache size before considering any Project 1 lever.

## Constitution Check

*GATE: checked before Phase 0 research and re-checked after Phase 1 design.*

| Principle | Status | How the plan meets it |
| --- | --- | --- |
| I. Git is the only path | Pass with deviation | `correlator`, Alertmanager routing, monitoring PVs, and policy updates all deploy through PRs synced by Argo CD; every Failure Lab fault that *is* a change arrives by PR. The non-change faults cannot (the commit would itself be a change event); see Complexity Tracking |
| II. Rebuildable from code | Pass | `/var/lab-data/monitoring/*` reuses the existing Terraform `extraMount`; `DirectoryOrCreate` handles empty hosts cleanly; rebuild drill proves `< 30 min` with `0` manual steps and history preserved (`SC-006`) |
| III. Gate before change | Pass | `correlator` runs in `sv-dev` (prod overlay at 0 replicas behind `prod-gate`); `restrict-host-path-volumes` updated and tested in CI and at admission; image signing + SBOM enforced by Kyverno `Deny` |
| IV. Ground truth (NON-NEGOTIABLE) | Pass | 3 tuning scenarios → ranker SHA256 frozen → $\ge 8$ pre-registered held-out Failure Lab scenarios; full precision, recall, Top-1/Top-2, abstention, latency, sample sizes, and misses published against 2 baselines |
| V. Observable by default | Pass | `correlator` ships `/healthz`, `/metrics`, JSON logs with `trace_id`, and OTel spans via `templates/service-fastapi`, plus its own RED dashboard |
| VI. Secure by default | Pass | Zero Kubernetes API permissions (`automountServiceAccountToken: false`); read-only telemetry queries; 10-pattern secret/PII redaction before Drain3/storage; non-root container; signed image; webhook token and Grafana credential come from Terraform-created Secrets, the Grafana one being its admin account, as for Argo CD's notifications (T114); see Complexity Tracking |
| VII. Modest app, deep platform | Pass | Zero feature additions to the marketplace itself; all work builds AIOps observability and evaluation capability |
| VIII. Declarative, reconciled infra | Pass with deviation | Monitoring static PVs use explicit `hostPath` under `/var/lab-data/monitoring/*` (just like Garage in Project 1); see Complexity Tracking. `correlator` makes zero cluster writes — outputs go only to Loki, Grafana annotations, `/metrics`, and its own PVC |

### Post-design re-check (after Phase 1 artifacts)

- Verified against [research.md](./research.md), [data-model.md](./data-model.md), [contracts/correlator.openapi.yaml](./contracts/correlator.openapi.yaml), and [contracts/evidence-bundle.schema.json](./contracts/evidence-bundle.schema.json).
- All 8 principles remain satisfied, with the deviations in Complexity Tracking. The `hostPath` allowlist entries for monitoring PVs mirror Project 1's accepted Garage pattern and are gated by an upfront VirtioFS spike.
- No LLM, no new cloud dependency, no real machine/account names (`ADR-0009`), and `$0` recurring cost preserved.

## Project Structure

### Documentation (this feature, `sorted-vintage-infra`)

```text
specs/002-change-correlation/
├── spec.md                            # Feature requirements, stories, SC-001..SC-007
├── plan.md                            # This file
├── research.md                        # R1-R7 design decisions and spike plans
├── data-model.md                      # SQLite tables, metrics, Loki/Grafana events, evaluation entities
├── quickstart.md                      # End-to-end validation guide
├── checklists/
│   └── requirements.md                # Spec quality validation checklist
├── contracts/
│   ├── README.md                      # Network, auth, and read-only boundary summary
│   ├── correlator.openapi.yaml        # OpenAPI 3.1 contract for correlator HTTP API
│   └── evidence-bundle.schema.json    # JSON Schema (Draft 2020-12) for Failure Lab bundles
└── tasks.md                           # T201-T235 executable task list
```

### Source Code & Records (across the three repositories)

```text
sorted-vintage-infra/
├── docs/
│   ├── adr/0010-deterministic-change-correlation-and-persistent-telemetry.md
│   ├── runbooks/rebuild.md            # Updated with monitoring PV persistence & drill results
│   └── verification-log.md            # Sprint 6 verification & SC-001..SC-007 rows
└── sprints/sprint-6/
    ├── sprint6.md                     # Actionable engineering spec (Tickets 6.1-6.6)
    ├── spikes.md                      # VirtioFS monitoring persistence + Drain3 benchmarks
    ├── evidence.md                    # Frozen ranker hash, scorecard, misses, baselines
    ├── verify_sprint6.sh              # Chains verify_sprint5.sh + Sprint 6 checks
    ├── sprint6_retro.md               # Closeout retro
    └── scenarios/                     # Pre-registered Failure Lab labels + saved EvidenceBundles

sorted-vintage-app/
└── services/correlator/               # Scaffolded from templates/service-fastapi
    ├── pyproject.toml                 # Pinned dependencies (drain3 after approval)
    ├── Dockerfile
    ├── app/
    │   ├── main.py                    # FastAPI routes + background 5-min miner loop
    │   ├── config.py                  # Env-driven thresholds, URLs, fallback graph
    │   ├── db.py                      # SQLite WAL schema & repositories
    │   ├── redact.py                  # 10-pattern redactor (reused from tools/explainer)
    │   ├── sources.py                 # Read-only Prometheus, Loki, Tempo HTTP clients
    │   ├── miner.py                   # Drain3 clustering, release tagging, spike detection
    │   ├── onset.py                   # SLI & RED onset estimation (t0)
    │   ├── topology.py                # Service-graph loader + declarative fallback
    │   ├── ranker.py                  # Pure deterministic scorer + abstention + config hash
    │   ├── emit.py                    # Loki verdict event, Grafana annotation, Prometheus metrics
    │   ├── evaluate.py                # Baseline comparators + scorecard math
    │   └── cli.py                     # Offline CLI: mine-once, correlate, score
    └── tests/
        ├── test_redact.py             # 10 planted secret/PII patterns
        ├── test_miner.py              # Template clustering, release novelty, spike flags
        ├── test_ranker.py             # Temporal/graph/log scores, abstention, post-onset
        ├── test_api.py                # Webhook contract, deduplication, read-only endpoints
        └── test_evaluate.py           # Reproducible scorecard + baseline checks

sorted-vintage-gitops/
├── policies/
│   └── restrict-host-path.yaml        # Add monitoringPaths allowlist for named static PVs
├── tests/policy/
│   ├── good/monitoring-pv.yaml        # Allowed monitoring static PV
│   └── bad/bad-monitoring-host-path.yaml  # Unlisted path/name refused
├── platform/observability/
│   ├── application.yaml               # Alertmanager webhook route + monitoring PVC bindings
│   ├── persistent-volumes/            # Static Retain PVs under /var/lab-data/monitoring/*
│   └── dashboards/
│       └── log-patterns.py            # New/spiking error patterns by release + correlations panel
└── services/correlator/               # Scaffolded from templates/service-gitops
    ├── base/                          # Deployment (Recreate), PVC, Service, SA, ServiceMonitor
    └── overlays/
        ├── dev/                       # 1 replica, Loki/Prometheus/Tempo/Grafana config
        └── prod/                      # 0 replicas until promoted via prod-gate
```

**Structure Decision**: reuse the established three-repo split (`infra` for specs/evals/docs/verify, `app` for `services/correlator` + tests, `gitops` for policies/platform/service manifests) so CI signing, `prod-gate`, Kyverno policy checks, and Argo CD reconciliation work unchanged.

## Complexity Tracking

| Violation | Why Needed | Simpler Alternative Rejected Because |
| --- | --- | --- |
| Explicit `hostPath` allowlist entries for monitoring static PVs in `restrict-host-path-volumes` (Principle VIII) | Prometheus, Loki, Tempo, and Alertmanager history must survive full Kind node destruction during rebuild drills (`SC-006`) so Project 2 windows and Project 3 baselines persist | Keeping volumes on Kind's default `local-path` wipes all history on every `make rebuild` (observed in Sprint 5's Dec 15 and Dec 19 drills). Exporting/re-importing raw TSDBs in scripts adds fragile imperative backup code. Mirroring Project 1's accepted `garage-data-<env>` allowlist keeps policy tight to named PVs only. |
| Non-change Failure Lab faults are injected by hand in `sv-dev`: Argo CD's application controller is paused and one service is scaled to 0, then the controller is restored and self-heal brings the service back (Principle I) | A non-change fault must leave no change event. A Git commit would create the very event the scenario says does not exist. Same method as Sprint 4's incidents 3 and 4 | Injecting by PR turns the scenario into a `config_sync`. Scaling without the pause is undone by self-heal in about 14 s, too short for an alert. Limits: `sv-dev` only, the non-change scenarios only, Richard approves each run, start and end times go in the scenario label, and no other sync is expected while the controller is paused, because the pause stops syncing for the whole lab, prod included |
| Terraform creates three more Secrets: `correlator-webhook` in `sv-dev` and in `monitoring`, and `correlator-grafana` in `sv-dev` (Principles VI and VIII) | Alertmanager and `correlator` need the same token, and `correlator` needs a Grafana login, before Argo CD syncs them; no secret may be in Git. Extends Project 1's accepted bootstrap-Secrets deviation | A Grafana service account with fewer rights has to be created inside a running Grafana, which is a manual step on a clean machine (Principle II). It stays the follow-up already noted for T114 |
