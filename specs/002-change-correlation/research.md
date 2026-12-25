# Research: Change Correlation and Release Log Intelligence (Project 2)

**Feature**: [spec.md](./spec.md) · **Plan**: [plan.md](./plan.md) · **Created**: 2026-12-20

Decisions made during Project 2 planning, reusing the patterns and constraints established in Project 1 (`specs/001-marketplace-local-cloud/research.md`, R1–R22).

## R1. Service placement and paved-road compliance

- **Decision**: build `correlator` as a new service in `sorted-vintage-app/services/correlator` with manifests in `sorted-vintage-gitops/services/correlator/{base,overlays/dev,overlays/prod}`, scaffolded from `templates/service-fastapi` and `templates/service-gitops` (`SC-007`). Deploy 1 replica in `sv-dev` (`strategy: Recreate` for single-writer SQLite PVC safety) and keep `sv-prod` at `0` replicas until promoted through `prod-gate`. Route Alertmanager notifications (`slo` and platform alerts, `send_resolved: true`) to `http://correlator.sv-dev.svc.cluster.local/webhooks/alertmanager`.
- **Rationale**: reusing the golden path gives `correlator` the exact same CI gates (`pre-commit`, `secret-scan`, `build result`, SonarQube Cloud), keyless cosign signing and SPDX SBOM attestation on `main`, Kyverno `Deny` admission, OpenTelemetry instrumentation, `/healthz`, `/metrics` `ServiceMonitor`, and a generated RED dashboard with zero platform-specific exceptions. It also dogfoods Project 1's SC-009 paved road.
- **Read-only boundary**: `correlator`'s `ServiceAccount` has **no** Kubernetes API `Role`/`ClusterRole` bindings and sets `automountServiceAccountToken: false`. All cluster inputs arrive via read-only HTTP queries to Prometheus (`:9090`), Loki (`:3100`), and Tempo (`:3200`) or Alertmanager webhook pushes; outputs go only to Loki (`/loki/api/v1/push` or structured stdout scraped by Alloy), Grafana (`/api/annotations`, login from the `correlator-grafana` Secret), Prometheus scraping (`/metrics`), and `correlator`'s own SQLite PVC (`SC-005`).
- **Alternatives considered**:
  - Workstation Python poller over SSH tunnels (zero cluster memory, but cannot receive Alertmanager webhooks directly or run continuously during lab sessions without a second process on the workstation).
  - Running inside `monitoring` namespace (bypasses `sv-dev` image-signature and registry enforcement in Kyverno, losing supply-chain parity).

## R2. Unified FastAPI service with 5-minute Drain3 loop vs. standalone CronJob (`T124`)

- **Decision**: run the Drain3 log-template miner as a scheduled background loop inside the `correlator` FastAPI process (every 5 minutes, plus on-demand via `correlator mine-once`) sharing one 256 MiB SQLite WAL database on a default `local-path` PersistentVolumeClaim, instead of deploying a separate `T124` CronJob.
- **Rationale**:
  - Prometheus scrapes `log_templates_new_total{service,env,level}` directly from `correlator`'s `/metrics` endpoint with no Pushgateway required.
  - Eliminates periodic 100–150 MiB CronJob pod creation spikes on the 12 GB single-node lab host.
  - Gives the Alertmanager webhook handler direct in-process read access to per-release template novelty with zero extra HTTP hops or dual-writer SQLite lock contention.
  - The core mining, ranking, and scoring logic lives in pure-Python modules reused verbatim by the offline CLI (`python -m correlator.cli {mine-once,correlate,score}`).
- **Note on persistence**: `correlator`'s own SQLite PVC holds derived correlation state and template history on `local-path` (rebuildable by replaying Loki after a drill if desired, or backed up/exported as JSON snapshots for Failure Lab evidence). Observability source data itself persists on host storage (R5).
- **Alternatives considered**:
  - Standalone `T124` CronJob writing to CloudNativePG (adds a new database role, Terraform Secret, migration path, Pushgateway or extra exporter, and dual-service overhead for a small template table).

## R3. Deterministic ranking model, symptom onset detection, and service graph

- **Decision**: rank candidate changes with a strictly deterministic, explainable weighted score $S(c) \in [0, 1]$ and an explicit abstention threshold $\theta$. No LLM participates in Project 2 ranking (deferred to Project 4 Investigator).
- **Symptom onset estimation (`t0`)**:
  - Multi-window burn-rate alerts lag real fault onset (for example, the Sprint 5 timed drill fired `CheckoutAvailabilityFastBurn` 24 minutes after the bad deploy). Using `alert.startsAt` directly penalizes the true culprit relative to a later benign deploy.
  - Query Prometheus over `[startsAt - 90m, startsAt]` at `30s` step for `slo:<sli>:bad_ratio_rate5m` (and per-service 5xx / latency ratios when available). Define `t0` as the start of the run of bad samples (above $1\times$ budget burn, at least two) that leads into the alert. Gaps of up to 3 minutes between bad samples are bridged, so an earlier, separate blip is not reached. Record `onset_source` (`sli_rate5m`, `service_red`, or `alert_starts_at` fallback).
- **Service dependency graph**:
  - Primary source: query Prometheus `traces_service_graph_request_total` (Tempo metrics-generator `service-graphs` processor) over the trailing 24 hours for directed edges `(client -> server)`. During Ticket 6.1/6.4, verify whether Tempo's `metricsGenerator` is enabled in `gitops/platform/observability/application.yaml` and measure its memory cost; keep it enabled only if Tempo stays comfortably under its 1280 MiB limit.
  - Declarative fallback map (always merged for cold starts or if metrics-generator stays off):
    - `browse` journey: `bff -> listings`
    - `checkout` journey: `bff -> orders -> {listings, payments}`, async `orders -> notifications`
  - **Decided 2026-12-22 (T219):** the static map decides which services are on a journey and how far away they are. Live service-graph edges only confirm it: they never shorten a distance and never add a service, because the live graph mixes the calls of every journey.
  - Record `topology_source` (`runtime_graph`, `merged`, or `static_fallback`) on every verdict.
- **Weighted score formula**:
  - **Temporal proximity** ($w_t = 0.35$):
    - `0.0` if `deployed_at > startsAt`
    - capped at `0.15` (and flagged `post_onset = true`) if `deployed_at > t0 + 60s`
    - $\exp(-(t_0 - \text{deployed\_at}) / \tau)$ with $\tau = 20\text{ min}$ for changes within $[t_0 - 90\text{m}, t_0 + 60\text{s}]$, `0.0` outside that window.
  - **Service-graph distance and symptom alignment** ($w_g = 0.35$), with distance counted in calls from the journey's entry service (`bff` = 0):
    - `1.0` at any distance if the changed service is on the alerted journey's dependency subgraph **and** its own RED error/latency rise began within 15 minutes after `deployed_at`
    - `0.8` at distance 0 or 1 without that rise (checkout: `bff`, `orders`; browse: `bff`, `listings`)
    - `0.5` at distance 2 or more over synchronous calls (checkout: `payments`, `listings`)
    - `0.2` if reached only over an asynchronous edge (checkout: `notifications`)
    - `0.0` if disconnected from the alerted journey (for example, `notifications` during a `BrowseAvailabilityFastBurn`).
  - **Release log-template novelty** ($w_l = 0.30$):
    - `1.0` if at least 1 `error`-level Drain3 template was first seen on `(service, version)` within 15 minutes after `deployed_at` (and before `startsAt`)
    - `0.6` if an existing `error`/`warning` template's rate spiked $\ge 5\times$ compared with the prior release baseline, starting within the same 15 minutes
    - `0.0` otherwise.
    - **Why 15 minutes**: without a limit, an innocent deploy 40 minutes before a non-change fault collects the fault's own new errors and scores up to 0.70; with it, at most 0.33. The cost, to be published with the results: a release whose fault first shows more than 15 minutes after it lands can be missed. The window is part of the frozen configuration.
  - **Total score**: $S(c) = 0.35 \cdot S_{\text{time}}(c) + 0.35 \cdot S_{\text{graph}}(c) + 0.30 \cdot S_{\text{logs}}(c)$.
  - **Post-onset order**: a `post_onset` candidate ranks below every pre-onset candidate, whatever its score, and is never the top suspect. The cap on time alone does not ensure this (such a deploy can still reach 0.70).
  - **Abstention & tie-breaking**: initial threshold $\theta = 0.40$ (may be adjusted once on the 3 tuning scenarios, then frozen with SHA256 digest before any held-out run). If the highest pre-onset $S(c) < \theta$ or there are no pre-onset candidates, emit `verdict = "no_correlated_change"`. Ties break deterministically by higher `S_graph`, then higher `S_logs`, then closer `abs(t0 - deployed_at)`, then alphabetical `(service, version)`.
  - **Start of the log and RED windows (decided 2026-12-22, T220):** both 15-minute windows start 60 seconds before `deployed_at`. The deploy event is written 10 to 35 seconds after new pods start, so a release's first errors can come before its own event.
- **What the freeze hash covers (decided 2026-12-22, T220)**: `ranker_config_hash` is a SHA256 over every setting and the source of `ranker.py`, `onset.py`, `topology.py` and `correlate.py`. A change to any of them changes the hash. The code that gathers the evidence is not in it, so the freeze (T229) also records the commit and image.
- **Edge case — lab startup burst**: ignore log bursts and alert noise during the first 3 minutes after a detected gap > 10 minutes in Prometheus `up` samples (or skip known startup windows) so waking the lab host does not blame the last pre-shutdown deploy.
- **Rationale**: every point in a verdict decomposes into exact numbers and human-readable reasons (`"deployed 11m before onset"`, `"1-hop checkout dependency"`, `"2 new error templates first seen on version abc123"`), satisfying auditability and the deterministic constraint.

## R4. Change-event classification without cluster or GitHub API tokens

- **Decision**: derive change classification solely from the `argocd-notifications` JSON stream already pushed to Loki (`namespace="argocd"`, `service="argocd-notifications"`, `event="deployed"` with fields `app`, `service`, `version`, `revision`, `env`) plus `correlator`'s persisted `change_events` table.
- **Classification rule** (per `(env, service)` ordered by arrival time):
  - First ever observation of `(env, service)`: `initial_baseline` (not blamed as a change if it predates lookback).
  - Unchanged `version` and unchanged `revision`: a re-sync (for example, self-heal restoring a service). Not stored and never a candidate.
  - Unchanged `version` with a new `revision`: `config_sync`.
  - Changed `version` that appeared in an earlier row for the same `(env, service)`: `rollback`.
  - Changed `version` never seen before for that `(env, service)`: `image_deploy`.
- **Known limits**:
  - `revision` is the whole gitops repository's commit, so a self-heal that runs after an unrelated merge can look like a `config_sync`. T213 confirmed this on 3 of 3 real self-heals ([spikes.md](../../sprints/sprint-6/spikes.md)); `--git-repo` can show offline whether the revision touched the service's path.
  - The event is sent only once the app is synced and Healthy, so a release that never becomes Healthy is never a candidate.
- **Optional offline enrichment**: the workstation CLI (`correlator correlate --git-repo ...`) may optionally attach local git commit subjects and changed file counts by matching `version` (`sorted-vintage-app`) or `revision` (`sorted-vintage-gitops`). The in-cluster service holds no GitHub token.
- **Rationale**: preserves Principle I and minimal-secret posture while covering the three change types required by `FR-001`.

## R5. Persistent observability storage across rebuild drills (`/var/lab-data/monitoring/*`)

- **Decision**: move Prometheus (`8Gi`), Alertmanager (`1Gi`), Loki (`5Gi`), Tempo (`5Gi`), and Grafana (`2Gi`, conditional on spike) onto static `Retain` PersistentVolumes backed by host directories under `/var/lab-data/monitoring/<component>`, reusing the existing `~/sv-data` Kind `extraMount` already declared in `terraform/modules/kind-cluster/main.tf`.
- **Why no Terraform cluster rebuild is required**: `terraform/modules/kind-cluster/main.tf` already bind-mounts `~/sv-data` at `/var/lab-data`. Adding subdirectories under `/var/lab-data/monitoring/` requires zero Kind node recreation and preserves Garage's existing `/var/lab-data/garage-dev` and `/var/lab-data/garage-prod` paths untouched.
- **Mandatory upfront spike (Ticket 6.1, before editing live GitOps)**:
  - Sprint 1's T108 spike proved Docker Desktop's `virtiofs` mount ignores POSIX ownership (every file lands owned by `bot` on the lab host; uid 1000 and arbitrary uids can write without a root init container).
  - **Unknowns to test on a throwaway Kind cluster**:
    1. Prometheus TSDB `mmap` and WAL segment replay under `virtiofs`.
    2. Loki SingleBinary TSDB + filesystem chunk store under `virtiofs`.
    3. Tempo block compaction and WAL under `virtiofs`.
    4. Grafana SQLite WAL file locking (`flock`) under `virtiofs`.
    5. Alertmanager `nflog` and silences storage under `virtiofs`.
  - **Pre-agreed fallback**: if Grafana SQLite reports locking/busy errors on `virtiofs`, leave Grafana's 2 GiB PVC on `local-path` (dashboards, datasources, and alert rules are declarative in Git, and correlation verdicts are dual-written to Loki) while persisting Prometheus, Loki, Tempo, and Alertmanager on `/var/lab-data/monitoring/*`. If any component's TSDB fails `mmap`/`flock` on `virtiofs`, record the exact error in `sprints/sprint-6/spikes.md` and hand back for a storage decision (for example, NFS/tmpfs-snapshot backup at `make down` or Garage-backed Loki/Tempo object storage) before touching the live lab.
- **Admission policy change**: extend `gitops/policies/restrict-host-path.yaml` (`restrict-host-path-volumes`) with an explicit `monitoringPaths` allowlist mapping only the named static PVs (`monitoring-prometheus`, `monitoring-alertmanager`, `monitoring-loki`, `monitoring-tempo`, and `monitoring-grafana` if spike passes) to `/var/lab-data/monitoring/<component>`. Update `gitops/tests/policy/good/` and `bad/` so CI and admission continue rejecting every unlisted hostPath PV (`SC-007`). Note in `Complexity Tracking` in `plan.md`.
- **One-time migration & rebuild behavior**: document the clean migration from existing `local-path` PVCs (optional one-time copy or fresh cutover into `/var/lab-data/monitoring/*` with `DirectoryOrCreate`) in `docs/runbooks/rebuild.md`. Note that `monitoring` data lives outside Kind, so empty-host clean installs auto-create directories via `DirectoryOrCreate` and existing-host rebuilds immediately reattach prior TSDB/log/trace history (`SC-006`).

## R6. Failure Lab evaluation protocol and freeze discipline (Constitution Principle IV)

- **Decision**: reuse the pre-registration and freeze discipline proven in Ticket 4.8 (`PLAN.md`):
  - **Tuning set (3 scenarios, `split: "tuning"`)**: used to verify webhook wiring, calibrate `tau`, factor weights, and abstention threshold `theta`, and check Drain3 `sim_th` / `depth` clustering settings.
  - **Freeze gate**: compute and record the SHA256 digest of the ranker module and configuration JSON (`ranker_config_hash`) in `sprints/sprint-6/evidence.md`. Do **not** change weights, threshold, or ranking logic while running held-out scenarios.
  - **Held-out set ($\ge 8$ scenarios, `split: "held_out"`, all in `sv-dev`, `sv-prod` untouched)**:
    1. Direct bad image in `payments` (new exception path on checkout) → expect `payments` #1.
    2. Direct bad image in `listings` (browse 5xx) → expect `listings` #1.
    3. Downstream dependency bad image (`orders` or `payments` affecting `bff` checkout SLO) → expect downstream service #1.
    4. Config-only sync breaking `orders` (unchanged image tag, new gitops revision) → expect `orders` (`config_sync`) #1.
    5. Multi-deploy distraction window (faulty `payments` deploy at `t - 15m`, benign `notifications` or `listings` deploy at `t - 3m` before `CheckoutAvailabilityFastBurn`) → expect `payments` #1 (beats naive *"most recent deploy"*).
    6. Non-change fault — dev `payments` stopped (plan.md, Complexity Tracking) with **no** deploy in the lookback window, expected alert `CheckoutAvailabilityFastBurn` → expect `no_correlated_change`.
    7. Non-change fault — the same fault with an innocent `orders` deploy ~40 min before it, inside the lookback window → expect `no_correlated_change`.
    8. Post-onset rollback deploy (bad `payments` release triggers onset `t0`; `orders`, the wrong service, is rolled back to its previous good version after `t0 + 60s` and before the alert, and checkouts keep failing) → expect bad release #1, rollback flagged `post_onset: true`. *Changed 2026-12-25, before the freeze and before any held-out label was registered. Until then the bad release itself was to be rolled back. That ends the failures, and the alert has no waiting time, so the rollback had to land within about a minute: 22 to 30% of simulated tries. Question and right answer are the same.*
    9. *(Optional bonus)* Benign deploy with no SLO alert → expect 0 false alerts and 0 false blame.
  - **Why not the Stripe forwarder**: stopping it delays payment but no request fails, and the SLO alerts only count failed or slow browse and checkout requests, so nothing would call `correlator`.
  - **Baselines reported side-by-side**:
    - Raw T123 burn-rate alerts (detects symptom; 0% root-cause attribution).
    - Naive *"most recent deploy before alert firing"* (single-rule temporal heuristic).
  - **Counting rules (fixed 2026-12-22, before any scored run)**:
    - Precision = right suspects / all runs where a change was blamed.
    - Recall = right suspects / all runs a change caused.
    - Blaming the wrong change lowers both.
    - Blaming a change when none was at fault lowers precision, and is also counted as false blame.
    - A correct abstention is reported separately.
    - A degraded or missing verdict is a miss and stays in the totals.
  - **Reporting honesty**: report exact fractions (`k of n`), sample sizes, confidence notes, latency p50/p95, and **every miss or wrong verdict** with root-cause notes (for example, missed onset estimation or unclustered log noise).

## R7. Memory budget and third-party dependency (`drain3`)

- **New dependency**: `drain3` (Apache 2.0, pure Python log-template miner; pin exact version $\ge 2$ weeks old in `services/correlator/pyproject.toml`). **Approval gate**: ask before installing `drain3` locally or committing it to `pyproject.toml`.
- **Redaction reuse**: port/reuse the 10-pattern redaction module and test fixture from `sorted-vintage-app/tools/explainer/explainer/redact.py` so `correlator` and `explainer` share the exact same secret/PII stripping guarantees (or extract later if a third consumer appears; avoid premature monorepo packaging in Project 2).
- **Memory projection (Checkpoint 5)**:
  - Baseline measured at Sprint 4 close / Sprint 5 steady state: pods 24h p95 **`9.14 GiB`** (trigger **`10.0 GiB`**; Docker Desktop cap `12 GB`).
  - Additions:
    - `correlator` (1 replica in `sv-dev`, 0 in `sv-prod`): `requests.memory: 64Mi`, `limits.memory: 256Mi`, expected steady RSS `90–120 MiB` (`+0.10 GiB`).
    - Tempo `metricsGenerator` (if enabled for runtime service-graph metrics): measure in Ticket 6.1/6.4; expected `+0.05–0.15 GiB`. Keep disabled if Tempo exceeds `1100 MiB` working set under its `1280Mi` limit.
  - Projected total: `~9.25–9.40 GiB` p95 — comfortably under the `10.0 GiB` trigger. Measure live after `correlator` deploys (Memory Checkpoint 5).
