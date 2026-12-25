# Tasks: Change Correlation and Release Log Intelligence

**Input**: Design documents from `specs/002-change-correlation/`
**Prerequisites**: [plan.md](./plan.md), [spec.md](./spec.md), [research.md](./research.md), [data-model.md](./data-model.md), [contracts/](./contracts/), [quickstart.md](./quickstart.md)
**Task IDs**: `T201`–`T235` (starts at `T201` to avoid colliding with Project 1's `T001`–`T126`). Project 1 backlog item `T124` (Drain3 log intelligence) is explicitly absorbed by Phase 3 (`T212`–`T217`).
**Tests**: Included for redaction, template mining, deterministic ranking, API contract compliance, policy rules, and Failure Lab reproducibility (`Constitution Principle IV`).
**Format**: `[ID] [P?] [Story] Description` with exact repository paths (`infra/` = `sorted-vintage-infra`, `gitops/` = `sorted-vintage-gitops`, `app/` = `sorted-vintage-app`).

---

## Phase 1: Setup & Spikes

**Purpose**: De-risk host-backed telemetry persistence on VirtioFS, benchmark `drain3` before installing, and prepare the golden-path scaffold inputs.

- [x] T201 Spike monitoring persistence on a throwaway Kind cluster mounting a scratch directory via Docker Desktop `virtiofs` (as the lab account `bot`): test Prometheus TSDB `mmap`/WAL replay, Alertmanager `nflog`/silences, Loki SingleBinary TSDB/chunks, Tempo block compaction/WAL, and Grafana SQLite WAL `flock`; record pass/fail and any fallback trigger (keeping Grafana on `local-path` if SQLite locking fails) in `infra/sprints/sprint-6/spikes.md` Done: all POSIX/TSDB/SQLite WAL primitives (`mmap`, `flock`, `lockf`, atomic rename, hardlink, dir `fsync`, SQLite `WAL`+`integrity_check` across container restart) passed for UIDs `1000`, `10001`, and `472` on `virtiofs` using cached `python:3.12.16-slim-bookworm` ([spikes.md](../../sprints/sprint-6/spikes.md)); real monitoring binary WAL replay to be confirmed during `T207` cutover
- [x] T202 [P] Verify whether Tempo's `metricsGenerator` (`service_graphs` processor) can run inside Tempo's `1280Mi` limit on saved/spike traffic and measure added working set; record result in `infra/sprints/sprint-6/spikes.md` (fallback: static topology map stays primary) Done 2026-12-25: pass, see spikes.md
- [x] T203 [P] Ask Richard for approval to install/pin `drain3` (Apache 2.0, release ≥ 2 weeks old, exact version), then run an offline clustering + memory micro-benchmark on a saved redacted Loki log snapshot from `sv-dev` (measuring RSS, CPU time, and `sim_th`/`depth` behavior); record in `infra/sprints/sprint-6/spikes.md` Done: approved and benchmarked `drain3==0.9.11` (`cachetools==4.2.1`, `jsonpickle==1.5.1`, 0 OSV advisories) on 188 saved lines, 5,000-line multi-release corpus, and **500 live `sv-dev` Loki lines** (0/10 planted leaks, 500/500 live `assert_clean()`, 9,901–30,879 lines/s, 28.4–29.5 MiB RSS); discovered live Loki lines are raw JSON so `T214` must extract `message` before Drain3 ([spikes.md](../../sprints/sprint-6/spikes.md))
- [ ] T204 Prepare Copier `--data-file` inputs for `services/correlator` (from `app/templates/service-fastapi` and `app/templates/service-gitops`), create SonarQube Cloud project `rclaye_sv-correlator` bound to `sorted-vintage-app`, and check `SONAR_TOKEN` renewal date (before `2027-02-01`)

**Checkpoint**: Spikes recorded; `drain3` version approved; no unverified assumptions remain before touching the live lab.

---

## Phase 2: Foundational — Persistent Telemetry & `correlator` Paved-Road Scaffold

**Purpose**: Land persistent monitoring storage (pending T201 pass) and get the signed `correlator` skeleton healthy in `sv-dev` under Kyverno `Deny`.

**⚠️ CRITICAL**: No user story implementation merges to the live lab before this phase completes.

- [x] T205 [US4] Update `gitops/policies/restrict-host-path.yaml` (`restrict-host-path-volumes`) with the explicit `monitoringPaths` allowlist mapping only the approved static PVs (`monitoring-prometheus`, `monitoring-alertmanager`, `monitoring-loki`, `monitoring-tempo`, and `monitoring-grafana` if T201 passed) to `/var/lab-data/monitoring/<component>` Done: gitops #159 (allowlist variable named `allowedPaths`; Grafana included since T201 passed); live in `kyverno-policies` 2026-12-20
- [x] T206 [P] [US4] Add `gitops/tests/policy/good/monitoring-pv.yaml` and `gitops/tests/policy/bad/bad-monitoring-host-path.yaml`, update `gitops/tests/policy/kyverno-test.yaml`, and confirm `scripts/policy-check.sh` refuses unlisted monitoring hostPaths while allowing the named PVs Done: gitops #159; `kyverno test` 60/60 (lab host) and CI `policy` job green
- [x] T207 [US4] Add static `Retain` PersistentVolumes in `gitops/platform/observability/persistent-volumes/` and bind `kube-prometheus-stack`, `loki`, `tempo` (and `grafana` if T201 passed) in `gitops/platform/observability/application.yaml` via PR; execute the documented one-time cutover and verify all pods bind and report healthy (`SC-006`, `SC-007`) Done 2026-12-21: gitops #160 (PVs), #161 (charts); cutover per [t207-cutover.md](../../sprints/sprint-6/t207-cutover.md), results in `docs/verification-log.md` (Sprint 6, Ticket 6.1). Real-binary WAL replay (left open by T201) confirmed for Prometheus, Loki and Tempo
- [x] T208 Scaffold `app/services/correlator/` from `app/templates/service-fastapi/` with pinned `pyproject.toml`, non-root `Dockerfile`, `/healthz`, `/metrics`, JSON logging with `trace_id`, OTel SDK, and `app/db.py` SQLite WAL schema from [data-model.md](./data-model.md) Done 2026-12-21: app #50 (`ca4ab87`)
- [x] T209 [P] Scaffold `gitops/services/correlator/{base,overlays/dev,overlays/prod}` from `app/templates/service-gitops/`: `strategy: Recreate`, `256Mi` PVC on default `local-path` in the dev overlay only (at 0 replicas a prod claim would stay Pending and keep `correlator-prod` from Healthy; the promotion adds it), `automountServiceAccountToken: false` with zero RBAC write bindings, `requests.memory: 64Mi`, `limits.memory: 256Mi`, `sv-dev` at 1 replica, `sv-prod` at 0 replicas, and generated RED dashboard Done 2026-12-21: gitops #162
- [x] T210 Merge `gitops` PR first, then `app` PR; confirm `build.yml` builds, scans (Trivy + SonarCloud), signs with cosign + SPDX SBOM, and Argo CD syncs `correlator-dev` admitted under Kyverno `Deny` (`SC-005`, `SC-007`) Done 2026-12-21: gitops #162, then app #50, then the deploy PR gitops #163; results in `docs/verification-log.md` (Sprint 6, Ticket 6.2)
- [x] T211 Run **Memory Checkpoint 5** after `correlator-dev` (and Tempo `metricsGenerator`, if enabled in T202) run under baseline traffic; record 24h p95 pod memory vs the `10.0 GiB` trigger in `infra/sprints/sprint-6/spikes.md` Done 2026-12-25: pass, see spikes.md

**Checkpoint**: Persistent monitoring PVs live and policy-enforced; signed, read-only `correlator` running in `sv-dev` under memory budget.

---

## Phase 3: User Story 2 — Release-Tagged Log Template Mining (`T124` absorbed) (Priority: P1)

**Goal**: Continuously mine redacted logs into Drain3 templates, tag each with the active release, flag new/spiking patterns, expose `log_templates_new_total`, and display patterns beside deploy annotations.

**Independent Test**: Ship a controlled release emitting repeated new error messages with dynamic IDs and a planted secret token; verify one redacted template appears tagged to that release within 10 minutes (`SC-004`).

- [x] T212 [P] [US2] Port/reuse the 10-pattern secret/PII redactor in `app/services/correlator/app/redact.py` (from `app/tools/explainer/explainer/redact.py`) and add `app/services/correlator/tests/test_redact.py` asserting zero leaks across all 10 planted patterns (`whsec_`, `sk_test_`, `rk_live_`, `pk_test_`, PaymentIntent client secret, `Bearer`, JWT, JSON password, `token=`, email) Done 2026-12-22: app #51, stricter than the explainer's redactor, which leaked on realistic lines (quoted values with spaces or commas, nested JSON, Basic auth, URL-encoded emails)
- [x] T213 [P] [US2] Implement read-only Loki and Prometheus HTTP clients in `app/services/correlator/app/sources.py` (GET-only allowlist, timeouts, startup-burst gap detection) and `argocd-notifications` ingestion + change classification (`initial_baseline`, `image_deploy`, `config_sync`, `rollback`; same version and revision = re-sync, not stored) in `app/services/correlator/app/db.py`. First read real self-heal events in Loki and record in `spikes.md` whether they carry the old or a newer revision (research R4) Done 2026-12-22: app #52
- [x] T214 [US2] Implement Drain3 template miner, cursor checkpointing, per-release counts, new-template and $\ge 5\times$ spiking detection in `app/services/correlator/app/miner.py`, plus `app/services/correlator/tests/test_miner.py` (dynamic IDs collapse, new release triggers `new`, rate jump triggers `spiking`, secret stripped before clustering) Done 2026-12-22: app #54
- [x] T215 [US2] Wire the 5-minute background miner loop, `GET /templates/new` endpoint (matching [correlator.openapi.yaml](./contracts/correlator.openapi.yaml)), and low-cardinality metrics (`log_templates_new_total{service,env,level}`, `log_templates_spiking_total`, `log_templates_mined_lines_total`, `correlator_miner_last_success_timestamp_seconds`) in `app/services/correlator/app/main.py` Done 2026-12-22: app #54
- [x] T216 [P] [US2] Add `mine-once` subcommand to `app/services/correlator/app/cli.py` for deterministic offline replay on saved log files Done 2026-12-22: app #54
- [ ] T217 [US2] Create `gitops/platform/observability/dashboards/log-patterns.py` adding the **"New error patterns by release"** panel and correlation verdict table beside deploy annotations; validate live in `sv-dev` and tick `T124` in `infra/specs/001-marketplace-local-cloud/tasks.md` with a note pointing to Project 2 Built and live since 2026-12-25: gitops #169, dashboard `sv-log-patterns` loaded in Grafana. Open: look at it in Grafana, then tick this and `T124`

**Checkpoint**: User Story 2 independently complete and verified (`SC-004`).

---

## Phase 4: User Story 1 — Deterministic Change Correlator & Alertmanager Integration (Priority: P1)

**Goal**: When an SLO burn-rate alert fires, estimate symptom onset `t0`, load runtime/fallback dependency graph, rank candidate changes deterministically (or abstain with `no_correlated_change`), and emit verdicts to Loki, Grafana annotations, and `/metrics`.

**Independent Test**: Send synthetic Alertmanager payloads covering direct release, downstream distraction, non-change fault, and post-onset rollback; confirm exact rankings, deduplication, and `< 30 s` live latency (`SC-001`).

- [x] T218 [P] [US1] Implement symptom onset estimation (`t0`) in `app/services/correlator/app/onset.py` querying `slo:<sli>:bad_ratio_rate5m` (and per-service RED ratios) over `[startsAt - 90m, startsAt]` with `alert_starts_at` fallback Done 2026-12-22: app #53
- [x] T219 [P] [US1] Implement service-dependency loader in `app/services/correlator/app/topology.py` reading Prometheus `traces_service_graph_request_total` merged with the declarative browse/checkout/async fallback map Done 2026-12-22: app #53
- [x] T220 [US1] Implement pure deterministic scorer in `app/services/correlator/app/ranker.py` (`S_time` 0.35, `S_graph` 0.35 by distance, `S_logs` 0.30, the 15-minute limit on RED-rise and log signals, post-onset candidates always below pre-onset ones, abstention threshold `theta`, deterministic tie-breaker, SHA256 `ranker_config_hash`) and `app/services/correlator/tests/test_ranker.py` covering every edge case, including: an innocent `orders` deploy 40 min before a fault that logs new `orders` errors abstains; a post-onset rollback with a new error template is never the top suspect Done 2026-12-22: app #53
- [x] T221 [US1] Implement verdict emitters in `app/services/correlator/app/emit.py`: stdout JSON (`event="correlation_verdict"` for Loki), Grafana annotation (`POST /api/annotations` anchored at `onset_at`), and `change_correlations_total` / `change_correlation_duration_seconds` metrics Done 2026-12-25: app #56; the first live verdict reached Loki, Grafana and the metrics (`docs/verification-log.md`, Ticket 6.4)
- [ ] T222 [US1] Replace the template's Keycloak check with the static `correlator-webhook` token on every route except `/healthz` and `/metrics` (constant-time comparison, refuse to start without a token, 401 tests; drop the unused `JWT_*`/`JWKS_URL` values in gitops), and wire `POST /webhooks/alertmanager` (with incident window deduplication and `resolved` lifecycle handling), `GET /correlations`, and `GET /correlations/{verdict_id}` in `app/services/correlator/app/main.py`, plus contract tests in `app/services/correlator/tests/test_api.py` matching [correlator.openapi.yaml](./contracts/correlator.openapi.yaml) Built and live since 2026-12-25: app #56, gitops #169. Open: `JWT_AUDIENCE`, `JWT_ISSUER` and `JWKS_URL` are still set in gitops
- [x] T223 [P] [US1] Add `correlate` subcommand to `app/services/correlator/app/cli.py` (with optional `--git-repo` local commit enrichment) operating on offline `EvidenceBundle` JSON files Done 2026-12-25: app #56
- [x] T224 [US1] Configure Alertmanager receiver and route in `gitops/platform/observability/application.yaml` sending `slo` and platform alerts (`send_resolved: true`) to `http://correlator.sv-dev.svc.cluster.local/webhooks/alertmanager` with the token from `correlator-webhook` (`alertmanagerSpec.secrets`, `http_config.authorization.credentials_file`), and mount `correlator-webhook` and `correlator-grafana` in `correlator-dev`; verify one live synthetic webhook triggers Loki + Grafana annotation within 30 s (`SC-001`) Done 2026-12-25: gitops #169; checked with a real alert instead of a synthetic webhook, verdict 1.6 s after the alert started

**Checkpoint**: User Story 1 independently complete and live in `sv-dev` (`SC-001`, `SC-005`).

---

## Phase 5: User Story 4 — Rebuild Drill Telemetry Persistence Proof (Priority: P2)

**Goal**: Prove pre-drill Prometheus, Loki, and Tempo telemetry survives a full single-command teardown-and-rebuild drill with zero manual steps.

**Independent Test**: Capture telemetry timestamps ≥ 1 hour pre-drill, run the rebuild drill (`-r5` to `-r6`), and confirm pre-drill data stays queryable afterward (`SC-006`).

- [x] T225 [US4] Update `infra/docs/runbooks/rebuild.md` with monitoring PV persistence behavior, empty-host `DirectoryOrCreate` expectations, and the pre/post telemetry continuity query step (checking Prometheus, Loki, and Tempo ≥ 1 h pre-drill) Done 2026-12-22
- [ ] T226 [US4] Execute the scheduled Jenkins rebuild drill (archives `-r5` → `-r6`, restore files returned to `initdb` afterward): record total rebuild duration (`< 30 min`), zero manual steps, exact DB counts, and pre-drill Prometheus/Loki/Tempo continuity proof in `infra/docs/runbooks/rebuild.md` and `infra/docs/verification-log.md` (`SC-006`)

**Checkpoint**: User Story 4 verified end to end (`SC-006`).

---

## Phase 6: User Story 3 — Failure Lab Ground-Truth Evaluation & Baselines (Priority: P1)

**Goal**: Satisfy Constitution Principle IV honestly: tune on 3 scenarios, freeze ranker SHA256, run ≥ 8 pre-registered held-out scenarios in `sv-dev`, and publish full scorecard vs two baselines including misses.

**Independent Test**: Run the `score` command in [quickstart.md](./quickstart.md) section 5 (it needs `--expected-hash`, the hash of the freeze) offline and reproduce the exact published scorecard (`SC-002`, `SC-003`).

- [x] T227 [US3] Implement `app/services/correlator/app/evaluate.py`, `app/services/correlator/tests/test_evaluate.py`, and the `score` CLI subcommand computing Top-1/Top-2 accuracy, precision, recall, non-change false-blame count, latency p50/p95, and side-by-side comparison vs raw burn-rate alerts and naive *"most recent deploy"*, validating bundles against [evidence-bundle.schema.json](./contracts/evidence-bundle.schema.json) Done 2026-12-25: app #55 (measures) and #57 (`score` command)
- [x] T228 [US3] Run **3 tuning scenarios** (`split: "tuning"`) in `sv-dev` (change faults by GitOps PR; any non-change fault only by the method and limits in plan.md's Complexity Tracking): verify webhook firing, onset estimation, Drain3 clustering, and calibrate `tau`, weights, and `theta` if needed; save snapshots under `infra/sprints/sprint-6/scenarios/tuning/` — Done 2026-12-25: three runs and one repeat, `sprints/sprint-6/evidence.md`; settings unchanged.
- [ ] T229 [US3] **Freeze gate**: lock `app/services/correlator/app/ranker.py` and weights/threshold config; record exact SHA256 `ranker_config_hash` and commit SHA in `infra/sprints/sprint-6/evidence.md` before registering any held-out run
- [ ] T230 [US3] Pre-register and execute **≥ 8 held-out scenarios** (`split: "held_out"`) in `sv-dev` (`sv-prod` untouched): direct bad `payments` image, direct bad `listings` image, downstream dependency bad image, config-only `orders` sync, multi-deploy distraction window, non-change fault: dev `payments` stopped (no deploy), the same fault with an innocent `orders` deploy ~40 min earlier, post-onset rollback deploy, and optional benign deploy with no alert; capture redacted `EvidenceBundle` JSON snapshots under `infra/sprints/sprint-6/scenarios/held_out/`
- [ ] T231 [US3] Run offline `score` over `held_out/`, verify reproducibility, and publish the full honest scorecard (exact fractions `k of n`, sample sizes, latency, baseline deltas, and **every miss**) in `infra/sprints/sprint-6/evidence.md` and `infra/docs/verification-log.md` (`SC-002`, `SC-003`)

**Checkpoint**: User Story 3 complete; Project 2 evaluation satisfies Constitution Principle IV.

---

## Phase 7: Gate 2 Polish, Docs & Verification

**Purpose**: Record architecture decision, automate Sprint 6 verification, and close out Project 2 cleanly.

- [x] T232 [P] Write `infra/docs/adr/0010-deterministic-change-correlation-and-persistent-telemetry.md` recording the deterministic ranker design (LLM deferred to Project 4), unified Drain3 loop (`T124`), and `/var/lab-data/monitoring/*` persistence trade-off Done 2026-12-22
- [ ] T233 Create `infra/sprints/sprint-6/verify_sprint6.sh` chaining `verify_sprint5.sh` first (`ONLY_SPRINT6=1` flag supported), then checking signed `correlator` pod under `Deny`, `automountServiceAccountToken: false`, zero RBAC write bindings, Alertmanager webhook route loaded, monitoring PVs bound to allowlisted paths, `correlator` `/metrics` and `log-patterns` dashboard present, and 24h p95 pod memory `< 10 GiB`; run from workstation and Jenkins (`SC-005`, `SC-007`) Written 2026-12-25 (infra #112); passes from the workstation with `ONLY_SPRINT6=1`. Open: the whole chain from the workstation, and a green Jenkins run (its verify stage stops in `verify_sprint1.sh`: the newest correlator commit on app `main` has no SonarQube Cloud check, T204)
- [ ] T234 [P] Summarize workbook updates needed for Chapter 22 (*Detection and change correlation*) and Chapter 24 (*Log intelligence*) as built, ready to apply to the claude.ai originals (do not edit local snapshots as originals)
- [ ] T235 Write `infra/sprints/sprint-6/sprint6_retro.md`, tick completed `T201`–`T235` tasks, publish the Gate 2 case study leading with its measured result, misses included (constitution, Development Workflow), and update `HANDOFF.md` with Gate 2 results and Project 3 (Anomaly Detection) readiness

---

## Dependencies & Execution Order

- **Phase 1 (Spikes)** → gates **Phase 2** (`T201` gates `T205`–`T207`; `T203` gates `T208` `drain3` pin).
- **Phase 2 (Foundational)** → blocks live deployment of Phases 3, 4, and 5 (`T208`–`T210` enable `correlator` PRs; `T207` enables `T225`–`T226`).
- **Phase 3 (`US2`, Drain3 `T124`)** and **Phase 4 (`US1`, Correlator)** share `db.py`/`sources.py`/`main.py`; `US2` feeds log-novelty into `US1`'s `S_logs`, so run `US2` core (`T212`–`T215`) before finishing `US1` live wiring (`T222`–`T224`).
- **Phase 5 (`US4` Rebuild Proof)** can run any time after `T207` (ideally after `correlator` is up so `verify_sprint6.sh` can exercise both).
- **Phase 6 (`US3` Failure Lab Eval)** requires Phases 3 and 4 live in `sv-dev` (`T227` can build in parallel with `T224`). **Never start `T230` before `T229` freezes the ranker hash.**
- **Phase 7 (Closeout)** depends on Phases 3–6.

---

## Phase 8: Convergence

**Purpose**: Work the spec and plan call for that no earlier task covers, found by `/speckit-converge` on 2026-12-21 with `T201`, `T203` and `T205`–`T210` built. The open tasks above are not repeated here. Each task says which earlier task it must come before.

- [x] T236 [US3] CRITICAL: Add a read-only `capture` subcommand to `app/services/correlator/app/cli.py` that saves one incident as a redacted `EvidenceBundle` (alert, change events, SLI and RED series, topology edges, log templates) valid against `contracts/evidence-bundle.schema.json`, with a test that `correlate` on the saved bundle gives the same verdict as the live run; before `T228` per US3/AC1 (missing) Done 2026-12-25: app #56; the capture of tuning run 1 replays to the live verdict
- [x] T237 [US1] Create the Secrets `correlator-webhook` (`sv-dev` and `monitoring`, one generated token) and `correlator-grafana` (`sv-dev`) in `infra/terraform/modules/secrets/main.tf`, applied through the approved `infra-terraform` pipeline; before `T224` per plan: Constitution Check VI (missing) Done 2026-12-25: infra #112, applied by Jenkins build 100
- [x] T238 [US2] Add `drain3==0.9.11` (approved in `T203`) to `app/services/correlator/requirements.in` and regenerate `requirements.txt` with its pinned dependencies; before `T214` per plan: Primary Dependencies (missing) Done 2026-12-22: app #54
- [x] T239 [P] [US1] Add `test_sources.py` (every Prometheus, Loki and Tempo request is a GET; anything else is refused before a connection opens), `test_onset.py` and `test_topology.py` (static fallback used and recorded when runtime data is missing) in `app/services/correlator/tests/`; with `T213`, `T218` and `T219` per SC-005 (missing) Done 2026-12-22: app #52 (`test_sources.py`) and #53 (`test_onset.py`, `test_topology.py`)
- [x] T240 [US1] Only if `T202` passes: enable Tempo's `service-graphs` processor and Prometheus's remote-write receiver in `gitops/platform/observability/application.yaml`, and confirm `traces_service_graph_request_total` returns data; before `T211`'s 24-hour measurement. If `T202` fails, close this as not needed: the static map stays primary per FR-004 (missing) Done 2026-12-22: gitops #164
