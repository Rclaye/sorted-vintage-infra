Sorted Vintage — Sprint 6 Actionable Engineering Specification
Document Status: **Draft 2026-12-20** (ready for review before execution)
Target Release: Sprint 6, Project 2 — Change Correlation & Release Log Intelligence
Author: Platform Engineering
Source: [specs/002-change-correlation/spec.md](../../specs/002-change-correlation/spec.md), [plan.md](../../specs/002-change-correlation/plan.md), [tasks.md](../../specs/002-change-correlation/tasks.md) (`T201`–`T235`); [sprint5_retro.md](../sprint-5/sprint5_retro.md) "Carried Forward"

1. Executive Summary & Sprint 6 Objective

Project 1 closed on 2026-12-19 with Sprint 5 finished 16 days ahead of schedule: every app image is signed and enforced in Deny mode, SLO burn-rate alerts fire and clear, a service template lands in dev in under 7 minutes, and a clean rebuild drill completes in 6 min 55 s with zero hand steps. Project 2 builds the first AIOps layer on top of that foundation: deterministic **change correlation** linked to **release-tagged log template mining** (absorbing Project 1 backlog `T124`), backed by **persistent host-mounted observability volumes** so telemetry history survives rebuild drills.

Sprint Objective
`verify_sprint6.sh` is green from the workstation and in Jenkins, running `verify_sprint5.sh` first; Prometheus, Alertmanager, Loki, Tempo (and Grafana if the VirtioFS spike passes) persist across a clean rebuild drill (`SC-006`); the signed, read-only `correlator` service runs in `sv-dev` under Kyverno `Deny` and receives Alertmanager webhooks; Drain3 flags new/spiking redacted error patterns per release within 10 minutes with 0 secret leaks (`SC-004`, `T124` absorbed); a deterministic, frozen ranker scores ≥ 8 held-out labeled Failure Lab scenarios in `sv-dev` against raw SLO alerts and naive *"most recent deploy"*, publishing full results including misses (`SC-002`, `SC-003`).

Proposed scope

| Ticket | In this sprint | Rough days |
| --- | --- | --- |
| 6.1 Spikes & persistent monitoring (`US4`) | VirtioFS monitoring spike, Tempo `metricsGenerator` check, `drain3` approval/benchmark, policy allowlist + static PVs under `/var/lab-data/monitoring/*` (`T201`–`T207`) | 2.5 |
| 6.2 `correlator` golden-path scaffold | Scaffold via `service-fastapi` + `service-gitops`, SonarCloud, signed deploy to `sv-dev`, zero RBAC writes, Memory Checkpoint 5 (`T208`–`T211`) | 1.5 |
| 6.3 Release log intelligence (`US2`, `T124`) | 10-pattern redactor, Drain3 5-min loop, `argocd-notifications` classifier, `log_templates_new_total`, `"New error patterns by release"` dashboard, `mine-once` CLI (`T212`–`T217`) | 2.5 |
| 6.4 Deterministic correlator (`US1`) | Onset `t0`, runtime/fallback topology, weighted ranker + abstention, Alertmanager webhook + Loki/Grafana emitters, `correlate` CLI (`T218`–`T224`) | 2.5 |
| 6.5 Failure Lab evaluation (`US3`) | Offline `score` CLI, 3 tuning runs → freeze SHA256 → ≥ 8 pre-registered held-out scenarios in `sv-dev`, honest scorecard vs 2 baselines (`T227`–`T231`) | 2.5 |
| 6.6 Rebuild proof, ADR-0010 & verify | Rebuild drill (`-r5` → `-r6`) proving telemetry survives, `ADR-0010`, `verify_sprint6.sh`, retro (`T225`–`T226`, `T232`–`T235`) | 1.5 |

About 13 working days total. Pace check dates can be set once Richard confirms his holiday/start schedule.

Pace checks (said out loud, ahead or behind, on each milestone)

| Checkpoint | Expected done | If ahead | If behind |
| --- | --- | --- | --- |
| Day 4 | 6.1 (spikes + persistent PVs live) and 6.2 (`correlator` healthy in `sv-dev`, Checkpoint 5 measured) | Start `T212`–`T213` redactor + sources | Keep Grafana on `local-path` and static topology fallback; revisit Tempo `metricsGenerator` later |
| Day 9 | 6.3 (`T124` log mining live) and 6.4 (Alertmanager webhook live in `sv-dev`) | Build `evaluate.py` and run tuning set early | Trim dashboard polish; keep core `log_templates_new_total` + Alertmanager verdict path |
| Day 13 | 6.5 (frozen held-out scorecard published) and 6.6 (rebuild persistence drill + `verify_sprint6.sh` green) | Draft workbook Ch. 22/24 notes and start Project 3 spec | Split held-out Failure Lab Gate 2 closeout into Sprint 7 rather than rushing or skipping evaluation |

Decisions carried in
- **Strictly deterministic in Project 2:** no LLM inside `correlator` (LLM root-cause synthesis stays in Project 4 Investigator).
- **Read-only boundary:** `correlator` uses `automountServiceAccountToken: false` with zero Kubernetes API write permissions; outputs go only to Loki, Grafana annotations, `/metrics`, and its own PVC.
- **Honest evaluation (Constitution Principle IV):** write scenario labels and rubrics *before* running fault injections; freeze ranker code & weights SHA256 after the 3 tuning runs; publish exact fractions (`k of n`), baselines, and every miss.
- **No machine/account names in Git (`ADR-0009`),** no secrets, no AI attribution in commits/PRs, no inline `#` comments in pasted shell commands.
- **Approval gates:** ask before installing `drain3` (pin exact release ≥ 2 weeks old), pushing, opening PRs, merging, deleting, or injecting cluster faults.
- **Token reminder:** renew `SONAR_TOKEN` before about `2027-02-01` (every app build fails at the scan with HTTP 403 once expired).

2. Lab Changes & Memory Checkpoint 5

Baseline measured at Sprint 4/5 steady state: pods 24h p95 **9.14 GiB** (trigger **10.0 GiB**; Docker Desktop cap 12 GB).

| Added / Changed | Where | Memory impact |
| --- | --- | --- |
| Static `Retain` PVs under `/var/lab-data/monitoring/*` (reusing existing `~/sv-data` `extraMount`) | `monitoring` namespace, `gitops/platform/observability/` | None |
| `correlator` Deployment (1 replica, `Recreate`, 256 MiB SQLite PVC, Drain3 loop) | `sv-dev` (`sv-prod` at 0 replicas) | ~+0.09–0.12 GiB (limit 256 MiB) |
| Tempo `metricsGenerator` (`service_graphs`, optional pending T202) | `monitoring` namespace | ~+0.05–0.15 GiB if enabled |
| Alertmanager webhook route + `"New error patterns by release"` dashboard | `monitoring` namespace | None |

**Trigger:** if Memory Checkpoint 5 puts 24h p95 over `10.0 GiB`, disable Tempo's `metricsGenerator` first (static fallback graph remains active), then reduce Drain3 cluster cache size before touching Project 1 services.

3. Actionable Engineering Tickets

Ticket 6.1 — Spikes & Persistent Monitoring Storage (`T201`–`T207`, `US4`)
Repos: infra (`sprints/sprint-6/spikes.md`), gitops (`policies/restrict-host-path.yaml`, `tests/policy/`, `platform/observability/`)
Story: As the platform owner, my metrics, logs, and traces survive rebuild drills without weakening admission controls or guessing about VirtioFS compatibility.
Acceptance Criteria:
- Throwaway Kind VirtioFS spike tests Prometheus, Alertmanager, Loki, Tempo, and Grafana storage; findings recorded in `spikes.md`.
- `restrict-host-path-volumes` allows only the named monitoring static PVs; CI policy tests prove unlisted hostPaths are still refused.
- Approved monitoring components bind to `/var/lab-data/monitoring/*` and stay healthy.
- `drain3` release approved (≥ 2 weeks old) and benchmarked offline on saved Loki logs.

Ticket 6.2 — `correlator` Golden-Path Scaffold (`T208`–`T211`)
Repos: app (`services/correlator/`), gitops (`services/correlator/`)
Story: As the platform owner, the new correlator service follows the exact same paved road as every marketplace service: signed, scanned, policy-enforced, and observable.
Acceptance Criteria:
- `correlator-dev` runs 1 replica in `sv-dev` (signed + SPDX SBOM admitted under Deny, `automountServiceAccountToken: false`, zero RBAC write bindings, `256Mi` PVC, RED dashboard live).
- `correlator-prod` exists at 0 replicas behind `prod-gate`.
- Memory Checkpoint 5 recorded in `spikes.md`.

Ticket 6.3 — Release-Tagged Log Intelligence (`T212`–`T217`, `US2`, `T124` absorbed)
Repos: app (`services/correlator/`), gitops (`platform/observability/dashboards/`)
Story: As an operator, I see new or spiking redacted error templates grouped by release next to deploy markers within 10 minutes of a release.
Acceptance Criteria:
- All 10 planted secret/PII patterns pass `test_redact.py` with 0 leaks.
- Repeated dynamic error lines collapse to one template tagged with active release; `log_templates_new_total{service,env,level}` increments and displays on the **Log patterns by release** dashboard.
- Offline `mine-once` CLI reproduces clustering from saved log files.
- `T124` marked absorbed/closed in `specs/001-marketplace-local-cloud/tasks.md`.

Ticket 6.4 — Deterministic Correlator & Alertmanager Wiring (`T218`–`T224`, `US1`)
Repos: app (`services/correlator/`), gitops (`platform/observability/application.yaml`)
Story: As an operator, when an SLO alert fires I get a ranked list of candidate changes (or `"no correlated change"`) anchored at symptom onset within 30 seconds.
Acceptance Criteria:
- Onset `t0`, topology loader (with static fallback), deterministic weighted scorer (`0.35` time / `0.35` graph / `0.30` logs), abstention threshold `theta`, and post-onset handling pass unit and contract tests.
- Alertmanager delivers firing/resolved alerts to `correlator-dev`; duplicate firings deduplicate cleanly; verdicts land in Loki JSON and Grafana annotations within 30 seconds (`SC-001`).
- Offline `correlate` CLI reproduces live verdicts from an `EvidenceBundle`.

Ticket 6.5 — Frozen Failure Lab Ground-Truth Evaluation (`T227`–`T231`, `US3`)
Repos: app (`services/correlator/`), infra (`sprints/sprint-6/scenarios/`, `sprints/sprint-6/evidence.md`, `docs/verification-log.md`)
Story: As a reviewer, I can verify Project 2's accuracy, abstention, and latency claims on held-out labeled incidents against simple baselines—misses included.
Acceptance Criteria:
- 3 tuning scenarios run first; ranker code & weights SHA256 frozen and recorded before any held-out run.
- ≥ 8 pre-registered held-out scenarios executed in `sv-dev` (`sv-prod` untouched), including non-change faults (with and without prior unrelated deploy), multi-deploy distraction, config-only sync, and post-onset rollback.
- Offline `score` CLI reproduces published metrics (`SC-002`, `SC-003`) side-by-side with raw burn-rate alerts and naive *"most recent deploy"*, publishing exact fractions and every miss.

Ticket 6.6 — Rebuild Proof, ADR-0010 & Verification (`T225`–`T226`, `T232`–`T235`)
Repos: infra (`docs/runbooks/rebuild.md`, `docs/adr/`, `sprints/sprint-6/`)
Story: As the platform owner, one script verifies both Projects 1 and 2, and a clean rebuild preserves pre-drill observability history.
Acceptance Criteria:
- Rebuild drill (`-r5` → `-r6`) completes in `< 30 min` with zero manual steps and pre-drill Prometheus, Loki, and Tempo history (≥ 1 hour) intact (`SC-006`).
- `ADR-0010` merged; `verify_sprint6.sh` passes from workstation and Jenkins (`SC-005`, `SC-007`); retro and `HANDOFF.md` updated.

4. Risks

| Risk | Mitigation |
| --- | --- |
| VirtioFS breaks SQLite `flock` (Grafana) or TSDB `mmap` (Prometheus/Loki/Tempo) | Mandatory throwaway spike (T201) before touching live cluster; Grafana falls back cleanly to `local-path` because dashboards are declarative and annotations dual-write to Loki |
| Burn-rate alert fires 15–30 min after bad deploy, making a later benign deploy look closer | Estimate symptom onset `t0` from `slo:<sli>:bad_ratio_rate5m` over `[startsAt - 90m, startsAt]` instead of using raw `alert.startsAt` |
| Pod memory crosses 10.0 GiB trigger | Memory Checkpoint 5 immediately after deploy; disable Tempo `metricsGenerator` first if needed (static fallback graph remains active) |
| Lab wake-up burst triggers phantom new-template spikes or false alerts | Suppress Drain3 spike flags and alert blame during the first 3 minutes after a scrape gap > 10 minutes |
| Alertmanager retry storms if `correlator` restarts | Fast 200 response path, `strategy: Recreate` with short startup, idempotent incident deduplication key |
| Tuning leaks into held-out accuracy | Strict 3-tuning / ≥ 8 held-out split; record `ranker_config_hash` SHA256 before registering held-out scenarios |
| `SONAR_TOKEN` expires (~`2027-02-01`) mid-sprint | Check and renew during T204 before any `correlator` PR runs |
