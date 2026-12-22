# Feature Specification: Change Correlation and Release Log Intelligence

**Feature Branch**: `002-change-correlation`
**Created**: 2026-12-20
**Status**: Draft
**Input**: Project 2 of the Sorted Vintage program. Automatically link SLO burn-rate alerts and service degradations to the deploys and configuration changes that preceded them, surface newly introduced or spiking error log patterns per release (absorbing Project 1 backlog item T124), preserve observability history across cluster rebuild drills, and evaluate every detection and attribution claim against labeled Failure Lab incidents with misses published.

## Clarifications

### Session 2026-12-20

- Q: Where does the change correlator run and how is it exercised? → A: As an in-cluster alert-triggered service in `sv-dev` (built, signed, and delivered on the same paved road as marketplace services) paired with an offline replay CLI for deterministic Failure Lab scoring. It reads telemetry and writes findings only to the observability stack and its own local state; it never modifies cluster or workload resources.
- Q: Which change events and signals are in scope? → A: Application deploys and configuration/manifest sync events already recorded on arrival, service-dependency topology, SLO/RED degradation onset timing, and continuous release-tagged log template mining (absorbing Project 1 backlog item T124). Terraform-apply events, Git diff summaries, and identity-realm change feeds are out of scope for Project 2.
- Q: Does Project 2 include a language model for ranking or explanation? → A: No. Ranking is strictly deterministic and explainable (weighted causal timing, service-graph distance and symptom alignment, and log-template novelty, with an explicit abstention threshold). Language-model root-cause synthesis stays in Project 4 (Investigator).
- Q: Should observability history survive full cluster teardown-and-rebuild drills? → A: Yes. Metrics, logs, traces, and alert state move to persistent host-backed storage outside the cluster node lifecycle so multi-session baselines carry into Projects 2 and 3.

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Operator receives ranked change suspects on an SLO alert (Priority: P1)

When an SLO burn-rate alert fires in an environment, the operator immediately sees a ranked list of recent deploys and configuration changes ordered by how strongly they explain the incident—along with the measured symptom onset time, each suspect's supporting evidence breakdown, and an explicit `"no correlated change"` verdict when no change clears the confidence threshold.

**Why this priority**: answering "what changed just before this started?" is the core value of Project 2 and the foundation for later investigation and remediation projects.

**Independent Test**: emit a synthetic alert payload against a saved set of recent change events, topology edges, and SLI time series (both offline and against live `sv-dev`); confirm a ranked verdict with per-factor scores is recorded alongside dashboards and logs within 30 seconds, and that a non-change alert produces `"no correlated change"`.

**Acceptance Scenarios**:

1. **Given** a service experiences a bad release followed by a checkout or browse SLO burn-rate alert, **When** the alert notification arrives, **Then** the system estimates when the degradation began, gathers candidate changes from the lookback window, ranks the faulty release first with its timing, topology, and log-novelty breakdown, and records the verdict in both structured logs and dashboard annotations.
2. **Given** a faulty change lands in a downstream dependency and a benign change lands later in an unrelated service before the alert fires, **When** the alert is evaluated, **Then** the downstream dependency change ranks ahead of the later unrelated deploy.
3. **Given** an SLO alert fires because of an external or operational fault with no qualifying recent change, **When** all candidate scores fall below the abstention threshold (or no candidates exist), **Then** the system records `"no correlated change"` rather than blaming an innocent deploy.
4. **Given** a mitigation or rollback deploys after the measured symptom onset time while the alert is still firing, **When** the alert is evaluated, **Then** that post-onset change is penalized or marked post-onset rather than ranked as the root cause.
5. **Given** both fast-burn and slow-burn alerts fire for the same journey and environment within the active incident window, **When** notifications arrive, **Then** the system deduplicates or links them to one incident correlation record instead of flooding dashboard annotations.

---

### User Story 2 - Operator sees new or spiking error log patterns per release (Priority: P1)

The platform continuously groups raw application and platform log messages into reusable message templates, associates each template with the active release when it was first seen, highlights templates that are newly introduced or spiking since the prior release, and feeds that novelty signal into change correlation. This story absorbs Project 1 backlog item `T124`.

**Why this priority**: new error templates appearing at a release boundary are one of the strongest deterministic signals separating a bad release from a coincidence, and they also serve Projects 3 and 4.

**Independent Test**: introduce a release in `sv-dev` that emits a previously unseen error message containing dynamic IDs (such as order IDs) and a planted sensitive token; confirm the repeated errors collapse into one redacted template tagged with the new release, the new-template counter increments for that service and environment, the pattern appears on the release dashboard within 10 minutes, and zero secret values are stored or exported.

**Acceptance Scenarios**:

1. **Given** a service emits repeated error log lines differing only in request-specific values, **When** the mining cycle runs, **Then** those lines are grouped into a single template with variable parts wildcarded and tagged with the active release and first-seen timestamp.
2. **Given** a new release emits an error template never observed on earlier releases, **When** the mining cycle completes, **Then** the template is flagged as new for that release, the low-cardinality new-template metric increments, and the pattern is visible next to release markers on dashboards.
3. **Given** an existing warning or error template's rate jumps sharply compared with the prior release baseline, **When** the mining cycle evaluates template counts, **Then** the template is flagged as spiking and exposed as a novelty signal to change correlation.
4. **Given** raw log lines contain sensitive values (such as webhook signing secrets, API keys, client secrets, bearer tokens, JWTs, passwords, query tokens, or email addresses), **When** lines enter the redaction stage, **Then** all sensitive values are replaced before template mining, persistence, or metric/log emission.

---

### User Story 3 - Evaluator scores correlation against labeled Failure Lab ground truth (Priority: P1)

Under Constitution Principle IV (non-negotiable), the evaluator prepares labeled Failure Lab fault scenarios in `sv-dev` with expected causes written before each run, separates tuning scenarios from held-out evaluation scenarios, runs the frozen correlator deterministically against both live alerts and saved offline evidence bundles, and publishes a full scorecard comparing the correlator against raw SLO burn-rate alerts and a naive `"blame the most recent deploy"` baseline—including sample sizes, methodology, confidence limits, and every miss.

**Why this priority**: an unscored correlator is a demo, not a deliverable; reproducible ground-truth scoring proves whether correlation actually improves triage over simple baselines.

**Independent Test**: run the offline scoring command over the saved labeled evidence bundles from the held-out Failure Lab suite; confirm it reproduces the exact published Top-1/Top-2 accuracy, precision, recall, abstention accuracy, latency, and baseline deltas from the frozen ranker without contacting the cluster.

**Acceptance Scenarios**:

1. **Given** a pre-registered Failure Lab scenario label written before fault injection, **When** the fault runs in `sv-dev` and is reverted cleanly, **Then** the exact evidence snapshot (alerts, change events, SLI series, topology edges, log templates) is captured for deterministic offline replay.
2. **Given** tuning is complete on the small tuning set, **When** the ranker weights and abstention threshold are frozen before held-out evaluation, **Then** all held-out scenarios are evaluated without modifying the ranker logic, weights, or threshold.
3. **Given** held-out scenarios include direct bad releases, downstream bad releases, configuration-only changes, multi-deploy distraction windows, non-change faults, a benign deploy with no alert, and a post-onset rollback, **When** the scorecard is generated, **Then** it reports Top-1 and Top-2 accuracy, precision, recall, false-blame count on non-change incidents, verdict latency, comparison against both baselines, sample sizes, and every misattributed or missed scenario.

---

### User Story 4 - Operator preserves telemetry history across cluster rebuilds (Priority: P2)

When the lab cluster is destroyed and rebuilt from code (`make rebuild`), pre-drill metrics, logs, traces, and alert state remain intact on persistent host-backed storage outside the cluster node lifecycle, with zero manual backup/copy steps and without breaking cluster admission policies.

**Why this priority**: Project 2's multi-hour correlation windows and Project 3's seasonal anomaly baselines cannot start from zero after every rebuild drill.

**Independent Test**: record telemetry markers at least 1 hour before a full teardown-and-rebuild drill, execute the single-command rebuild, and verify the pre-drill metrics, logs, and traces remain queryable afterward with zero manual file copying and all policy checks passing.

**Acceptance Scenarios**:

1. **Given** the cluster has recorded metrics, logs, and traces for at least 1 hour prior to teardown, **When** a full teardown and rebuild completes from code, **Then** those pre-drill series, log lines, and traces are immediately queryable afterward.
2. **Given** observability storage uses host-backed persistent volumes approved by policy, **When** policy checks run in CI and at cluster admission, **Then** only the explicitly designated observability volumes are permitted and arbitrary host-path mounts remain refused.
3. **Given** a fresh rebuild finishes, **When** the platform's end-to-end verification checks run, **Then** total rebuild duration remains within the 30-minute target and no manual recovery steps are required.

---

### Edge Cases

- **Unrelated earlier deploy before a non-change fault**: if an innocent deploy ran 40 minutes earlier and a non-change fault (such as a stopped checkout dependency) triggers an alert, the correlator must abstain (`"no correlated change"`) rather than assigning high blame solely because a change exists in the window.
- **Benign distraction deploy after a faulty deploy**: when a faulty change lands in a critical checkout dependency at `t - 15m` and an unrelated benign change lands at `t - 3m`, topology reachability, per-service degradation, and new log templates must rank the faulty change above the newer benign one.
- **Post-onset rollback or mitigation**: a deploy arriving after the measured symptom onset time (for example, a manual or automated rollback during an active outage) must be flagged as post-onset and must not outrank the pre-onset trigger.
- **Lab wake-up and session start burst**: startup noise right after the lab host powers back on must not generate phantom new-release blame against the last deploy prior to shutdown.
- **No prior telemetry for a new service or cold start**: when dynamic service-graph metrics are absent or sparse, ranking must fall back cleanly to the declarative service dependency map and log a clear indicator that fallback topology was used.
- **Duplicate and resolved alert notifications**: repeated webhook firings for the same alert fingerprint and `resolved` notifications must update or link cleanly without emitting duplicate annotations.
- **Empty change history or unavailable telemetry backend**: if a read backend temporarily times out during evaluation, the correlator must return a clear partial/degraded status or error metric without crashing or inventing suspect entries.
- **Sensitive values inside logs**: all 10 planted secret/PII patterns (`whsec_`, `sk_test_`, `rk_live_`, `pk_test_`, PaymentIntent client secrets, bearer tokens, JWTs, JSON password fields, URL `token=` parameters, and email addresses) must be redacted prior to template mining and storage.
- **Rebuild with existing vs. empty host telemetry directory**: a clean machine with an empty host data directory must initialize cleanly with zero manual directory seeding, while a rebuild on an existing host preserves stored history.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-001**: System MUST ingest deployment and configuration sync events emitted on arrival (service, version, gitops revision, environment, arrival timestamp) and classify each as an image deploy, a rollback to a previously seen version, or a config-only sync (version unchanged, revision changed). A repeated event with the same version and revision (an Argo CD self-heal or re-sync) MUST NOT become a candidate change.
- **FR-002**: System MUST accept alert firing and resolution notifications for environment SLO and platform alerts, deduplicate repeated notifications for the same active incident window, and correlate each firing alert without blocking or failing Alertmanager delivery.
- **FR-003**: System MUST estimate the incident symptom onset time (`t0`) from recent SLI and per-service error/latency time series over a configurable lookback window prior to alert firing, accounting for alert evaluation window lag.
- **FR-004**: System MUST evaluate candidate changes using a service-dependency graph derived from runtime trace-generated service-map metrics, with a declarative fallback topology covering the browse and checkout paths (including asynchronous notification delivery) when runtime graph data is unavailable.
- **FR-005**: System MUST rank candidate changes using a strictly deterministic, explainable weighted scoring function combining (a) causal temporal proximity to symptom onset, (b) service-graph reachability and per-service symptom alignment, and (c) release-linked log-template novelty. No language model may participate in Project 2 ranking.
- **FR-006**: System MUST return an explicit `"no correlated change"` verdict when no candidate change exists in the lookback window or when the highest candidate score falls below a configurable, pre-frozen abstention threshold.
- **FR-007**: System MUST write correlation verdicts exclusively to observability outputs (structured log records, dashboard annotations, and low-cardinality metrics) and its own persistent state, with zero write permissions to cluster or workload resources.
- **FR-008**: System MUST expose read-only query endpoints for recent correlation verdicts, individual verdict breakdowns, and newly flagged log templates, plus health and metrics endpoints consistent with platform observability standards.
- **FR-009**: System MUST provide an offline replay CLI that runs the exact same correlation, log-mining, and scoring logic over saved evidence bundles and outputs structured rankings and baseline comparisons without cluster access.
- **FR-010**: System MUST continuously mine container and service log lines into normalized message templates tagged with service, environment, severity level, active release, first-seen timestamp, and rolling count (`T124` absorbed).
- **FR-011**: System MUST flag log templates that are newly seen on the active release or spiking relative to the prior release baseline, expose a low-cardinality counter metric labeled only by `service`, `env`, and `level`, and display new error patterns per release alongside release markers on dashboards.
- **FR-012**: System MUST apply redaction across all 10 secret and PII pattern classes before any log text enters template mining, persistent storage, verdict output, metrics, or dashboard annotations.
- **FR-013**: System MUST maintain a structured ground-truth format for Failure Lab scenarios recording scenario ID, split (`tuning` or `held_out`), injection time, recovery time, fault type, expected culprit (or `none` for non-change incidents), expected alert, and pre-registered scoring rule written before execution.
- **FR-014**: System MUST compute and report evaluation metrics comparing the frozen correlator against both (a) raw SLO burn-rate alerts (no attribution) and (b) the naive `"most recent deploy"` heuristic, including Top-1 accuracy, Top-2 accuracy, precision, recall, non-change false-blame count, verdict latency, sample sizes, and every missed or wrong case.
- **FR-015**: System MUST persist metrics, logs, traces, and alert state on host-backed storage outside the cluster node lifecycle so telemetry survives full teardown-and-rebuild drills with zero manual copy steps, while keeping admission policy scoped solely to those designated volumes.
- **FR-016**: All new workloads MUST run non-root with bounded CPU and memory requests/limits, pass CI and cluster admission policy checks (including artifact signing and SBOM attestation on `main`), and run with zero Kubernetes API mutation permissions.

### Key Entities

- **Change Event**: a timestamped arrival record for an environment change—environment, service, classification (`image_deploy`, `config_sync`, `rollback`), version identifier, gitops revision, arrival time, and prior version.
- **Incident Trigger**: a deduplicated firing alert context—incident ID, alert fingerprint, alert name, environment, target journey or SLI, severity, `starts_at`, `ends_at`, estimated symptom onset `t0`, and `onset_source`.
- **Service Dependency Edge**: a directed caller-to-callee relationship (`source_service`, `target_service`, `transport` sync or async, `source` runtime or fallback) used to compute blast radius and reachability distance.
- **Log Template**: a redacted, wildcarded log message pattern—template ID, service, environment, level, template text, first-seen release, first-seen timestamp, last-seen timestamp, per-release counts, and status (`known`, `new`, `spiking`).
- **Correlation Verdict**: the deterministic output for an incident trigger—verdict ID, incident ID, status (`correlated` or `no_correlated_change`), abstention threshold used, ranker config version/hash, top suspect summary, ranked candidate list, evaluated timestamp, and computation latency.
- **Candidate Suspect**: one scored change event within a verdict—change event reference, total score, temporal sub-score, topology/symptom sub-score, log-novelty sub-score, post-onset flag, and plain-language factor reasons.
- **Failure Lab Scenario**: a pre-registered ground-truth test case—scenario ID, split (`tuning` or `held_out`), description, fault category, injection/revert window, expected culprit (or `none`), expected alert, rubric, and reference to its frozen evidence bundle.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: Correlation verdict latency is under 30 seconds from alert notification arrival in the live environment, and under 5 seconds per scenario in offline replay mode.
- **SC-002**: Across at least 8 held-out labeled Failure Lab evaluation runs (distinct from tuning runs), Top-1 culprit accuracy on change-induced incidents is at least 75% and exceeds the naive `"most recent deploy"` baseline, with full sample sizes, method, and all misses published.
- **SC-003**: Across labeled non-change Failure Lab incidents (at least 2 held-out runs, including one with an unrelated earlier deploy inside the lookback window), the correlator abstains with `"no correlated change"` rather than falsely blaming an innocent deploy (0 high-confidence false attributions in the baseline non-change suite), with precision and false-attribution counts reported.
- **SC-004**: A newly introduced error log pattern emitted by a release in `sv-dev` is detected, grouped into one template, tagged to that release, surfaced in metrics and on the dashboard within 10 minutes under baseline traffic, and passes the 10-pattern secret/PII redaction test with 0 leaks.
- **SC-005**: Correlation and log-mining workloads perform 0 mutations to live cluster or workload resources (verified by RBAC permissions, read-only client contract checks, and live cluster audit).
- **SC-006**: Pre-drill metrics, logs, and traces recorded at least 1 hour before teardown remain queryable after a full single-command platform rebuild with 0 manual steps, keeping total rebuild duration under 30 minutes.
- **SC-007**: All new workloads pass automated CI and cluster admission policy enforcement (signed artifact, SBOM attestation, non-root execution, CPU/memory bounds, restricted host paths), and 24-hour 95th-percentile total cluster pod memory stays below the 10 GiB platform trigger.

## Assumptions

- Project 1's platform remains healthy: Argo CD emits arrival change events to Loki and Grafana annotations, SLO recording rules and multi-window burn-rate alerts run in Prometheus/Alertmanager, container logs flow through Alloy with `whsec_` and Stripe key redaction, and Tempo exports traces (with service-map metrics enabled or configured).
- Argo CD emits a change event only after a sync succeeds and the application is Healthy. A release that never becomes Healthy therefore produces no event and cannot be named as a suspect; Argo CD's own unhealthy-application alert covers it. Failure Lab bad releases must become Healthy and fail on requests.
- The lab continues to run in working sessions on one 16 GB arm64 lab host (12 GB allocated to containers) and one workstation; no cloud spend or paid third-party services are introduced ($0 recurring cost).
- All Failure Lab fault injections execute in `sv-dev` only; `sv-prod` remains untouched except for promoted, approved changes.
- Because the lab produces tens of labeled incidents rather than thousands, evaluation reports exact fractions (for example, `6 of 8`) alongside percentages and avoids overclaiming statistical power.
- Existing `T124` backlog scope is fully absorbed by User Story 2 and marked complete once Project 2's log-mining acceptance criteria pass.
- Carryover Project 1 items outside Project 2's scope (Jenkins agent offline > 15 m alert, promoting signed `orders`/`notifications` to `sv-prod`, synthetic sellers `T090`, Jenkins comparison `T099`/`T102`) stay tracked in `HANDOFF.md` and are not required to satisfy Project 2's acceptance criteria unless explicitly scheduled.
