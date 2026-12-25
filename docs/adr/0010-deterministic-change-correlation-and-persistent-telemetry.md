# ADR-0010: Deterministic change correlation, one log-mining loop, and telemetry that survives a rebuild

- **Status:** Accepted
- **Date:** 2026-12-22 (decided in Project 2's research R2, R3 and R5; volumes live since 2026-12-21, T207; ranking core and log miner merged 2026-12-22, T214–T220; the alert webhook and the verdict outputs are not merged yet, T221–T224)
- **Related:** ADR-0002 (Git is the only path to the cluster), ADR-0006 (policy in CI and at admission), Constitution Principles II, IV, VI and VIII, FR-005, FR-006, FR-010, FR-015, SC-006, T124.

## Context

When an SLO burn-rate alert fires, the first question is what changed just before. Project 2 answers it with a service, `correlator`, that names the deploy or config change most likely to have caused the alert, or says that none did. Three questions had to be answered:

- **How it decides.** Principle IV asks for results scored against labelled incidents, with every miss published. That needs a method that gives the same answer for the same input and can be frozen before it is scored.
- **Where log mining runs.** New error patterns on a release are one of its signals. Project 1 had planned log mining as a CronJob of its own (T124). The lab has one node, a 12 GB cap, and a 10 GiB trigger for total pod memory.
- **Where telemetry lives.** Prometheus, Loki and Tempo kept their data inside the Kind node, so each rebuild drill erased it. Project 2 looks back over hours, and Project 3 needs longer baselines.

## Decision

- **A deterministic ranker that can abstain, and no language model.** Each change in the 90 minutes before the symptom began gets a score from 0 to 1: how close it was in time (0.35), where its service sits on the failing journey and whether that service got worse (0.35), and whether the release brought new or spiking error patterns (0.30). Below the threshold of 0.40 the verdict is `no_correlated_change`. A change that landed more than 60 seconds after the symptom began is never the suspect. The settings and the scoring code get one SHA256 hash, recorded before the held-out runs. A language model for root-cause analysis is deferred to Project 4.
- **One log-mining loop, inside the correlator.** Every 5 minutes it groups redacted log lines into patterns (Drain3) and stores them in the same SQLite file as the change events and verdicts. This absorbs T124: no CronJob, no second database, no Pushgateway.
- **Telemetry on host-backed volumes, with a narrow allowlist.** Prometheus, Alertmanager, Grafana, Loki and Tempo use static `Retain` PersistentVolumes at `/var/lab-data/monitoring/<component>`, on the Kind mount Garage already uses. The policy `restrict-host-path-volumes` allows exactly those five names, each at its own path, next to Garage's two. Every other hostPath volume is still refused, in CI and at admission.

## Consequences

- **Every verdict can be explained and repeated.** It breaks down into three numbers and plain reasons, and the same saved evidence gives the same result offline.
- **No accuracy is claimed.** Nothing has been scored yet. The Failure Lab runs (T228–T231) will give the first figures.
- **The correlator can only observe.** It has no Kubernetes API access. It writes to Loki, Grafana annotations, its own metrics and its own volume.
- **The correlator's own state does not survive a rebuild.** It is on `local-path` and holds derived data ([runbook](../runbooks/rebuild.md#the-correlators-state-file)).
- **Monitoring data now outlives the cluster.** It takes space on the lab host's disk until its retention limit removes it. That it survives a full rebuild is still to be proven (T226).
- **The allowlist is an exception to keep small.** The mount behind `/var/lab-data` does not enforce file ownership, so the policy is what keeps other workloads out.

### Known limits of the ranking

These were computed and tested in the ranking core. They are not lab results.

- **An innocent deploy shortly before a fault that no change caused is blamed.** For `bff` or `orders`, "shortly" is less than about 21 minutes: at 3 minutes the deploy scores 0.581 against the 0.40 threshold. At distance 2 (`listings` and `payments` on the checkout journey) it is about 9 minutes. On the browse journey `listings` is at distance 1, so there it is about 21 minutes too.
- **It is worse if the fault makes that same service fail.** The deploy then collects the fault's errors as its own and can reach 0.951. The 9-minute limit no longer holds in that case.
- **The threshold alone cannot fix this.** A real culprit with the same timing and symptoms gets the same score.
- **A release whose fault first shows more than 15 minutes after it lands can be missed.** Errors and new log patterns count for a deploy only if they begin within 15 minutes of it. Without that limit, older innocent deploys would be blamed more often.
- **A release that never becomes Healthy is never a candidate.** Argo CD sends the deploy event only once the app is synced and Healthy.
- **A self-heal after an unrelated merge can look like a config change.** The event carries the whole repository's newest commit. It did so in 3 of 3 real self-heals (T213).

## Alternatives considered

- **A language model that ranks or explains.** It could read evidence the score ignores, but its answers vary between runs and cannot be frozen before scoring. Deferred to Project 4.
- **Blame the most recent deploy.** The simplest rule. It never abstains, and it blames a harmless deploy that lands after the faulty one. Kept as a baseline to score against.
- **A separate CronJob for log mining, writing to Postgres (T124 as planned).** It adds a database role, a Secret, migrations, a way to export metrics, and a memory spike of 100 to 150 MiB on every run.
- **Keep telemetry on `local-path`.** No policy exception, but every rebuild erases the history.
- **Export and re-import the telemetry around a rebuild.** Adds fragile backup scripts, where a volume that stays needs none.
