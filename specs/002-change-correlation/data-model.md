# Data Model: Change Correlation and Release Log Intelligence

**Feature**: [spec.md](./spec.md) · **Plan**: [plan.md](./plan.md) · **Research**: [research.md](./research.md)

All timestamps are UTC ISO-8601 strings (`Z` suffix) in JSON/HTTP and UTC epoch/ISO-8601 `TEXT` in SQLite. IDs are UUIDv7 strings (or deterministic content hashes where noted). Zero PII or secret values may enter any table, metric label, log line, or annotation (`FR-012`).

---

## 1. SQLite State (`correlator`, 256 MiB PVC, WAL mode)

### `change_events`

Arrival records ingested from the `argocd-notifications` Loki stream (`event="deployed"`).

| Column | Type | Rules |
| --- | --- | --- |
| `event_id` | TEXT PK | SHA256 of `(env, service, version, revision, deployed_at)` for idempotent ingestion |
| `env` | TEXT NOT NULL | e.g., `sv-dev`, `sv-prod` |
| `app_name` | TEXT NOT NULL | Argo CD Application name (e.g., `payments-dev`) |
| `service` | TEXT NOT NULL | Service name without `-dev`/`-prod` suffix |
| `version` | TEXT NOT NULL | Image tag (commit SHA) or chart version |
| `revision` | TEXT NOT NULL | GitOps commit SHA synced by Argo CD |
| `prior_version` | TEXT NULL | Previous `version` observed for `(env, service)` |
| `change_type` | TEXT NOT NULL | Enum: `initial_baseline`, `image_deploy`, `config_sync`, `rollback`. A re-sync (same version and revision as the previous row) is not stored |
| `deployed_at` | TEXT NOT NULL | UTC timestamp when Argo CD marked sync Succeeded & Healthy |
| `ingested_at` | TEXT NOT NULL | UTC timestamp stored by `correlator` |

Index: `(env, service, deployed_at DESC)`.

### `log_templates`

Unique Drain3-mined message patterns after 10-pattern secret/PII redaction (`FR-010`, `FR-012`).

| Column | Type | Rules |
| --- | --- | --- |
| `template_id` | TEXT PK | SHA256 of `(env, service, level, drain_cluster_template)` |
| `env` | TEXT NOT NULL | Environment namespace |
| `service` | TEXT NOT NULL | Normalized service label |
| `level` | TEXT NOT NULL | Lowercase severity (`error`, `warning`, `info`, `unknown`) |
| `template_text` | TEXT NOT NULL | Redacted message with variable tokens replaced by `<*>` |
| `first_seen_release` | TEXT NOT NULL | Active `version` (or `unknown`) on first observation |
| `first_seen_at` | TEXT NOT NULL | UTC timestamp of first matched line |
| `last_seen_at` | TEXT NOT NULL | UTC timestamp of latest matched line |
| `total_count` | INTEGER NOT NULL | Cumulative lines matched |

### `template_release_counts`

Per-release counts enabling new vs. spiking detection across release boundaries.

| Column | Type | Rules |
| --- | --- | --- |
| `template_id` | TEXT NOT NULL | FK → `log_templates.template_id` |
| `version` | TEXT NOT NULL | Active release identifier |
| `line_count` | INTEGER NOT NULL | Count observed during that release window |
| `rate_per_hour` | REAL NOT NULL | Smoothed rate computed over observed release minutes |
| `status` | TEXT NOT NULL | Enum: `known`, `new`, `spiking` |
| `updated_at` | TEXT NOT NULL | UTC timestamp |

Primary key: `(template_id, version)`.

### `miner_checkpoints`

Tracks last polled Loki nanosecond cursor per stream so restarts do not re-count lines.

| Column | Type | Rules |
| --- | --- | --- |
| `stream_key` | TEXT PK | e.g., `app_logs:sv-dev`, `argocd_events` |
| `last_ts_ns` | TEXT NOT NULL | High-watermark Loki timestamp in nanoseconds |
| `updated_at` | TEXT NOT NULL | UTC timestamp |

### `correlation_verdicts`

One persisted deterministic verdict per deduplicated incident window.

| Column | Type | Rules |
| --- | --- | --- |
| `verdict_id` | TEXT PK | UUIDv7 |
| `incident_id` | TEXT NOT NULL | Deduplication key: SHA256 of `(env, journey_or_service, window_bucket)` |
| `alert_fingerprint` | TEXT NOT NULL | Alertmanager fingerprint |
| `alert_name` | TEXT NOT NULL | e.g., `CheckoutAvailabilityFastBurn` |
| `env` | TEXT NOT NULL | Target namespace (`sv-dev`, `sv-prod`) |
| `journey` | TEXT NULL | `browse`, `checkout`, or `platform` |
| `severity` | TEXT NOT NULL | `critical`, `warning`, `info` |
| `status` | TEXT NOT NULL | Alert lifecycle: `firing`, `resolved` |
| `verdict` | TEXT NOT NULL | Enum: `correlated`, `no_correlated_change`, `degraded` |
| `abstention_threshold` | REAL NOT NULL | Frozen `theta` used (initial `0.40`) |
| `ranker_config_hash` | TEXT NOT NULL | SHA256 of all ranking settings (weights, `tau`, `theta`, windows, onset settings and the static journey map) and the source of `ranker.py`, `onset.py`, `topology.py` and `correlate.py` |
| `starts_at` | TEXT NOT NULL | Alert `startsAt` UTC |
| `ends_at` | TEXT NULL | Alert `endsAt` UTC (when resolved) |
| `onset_at` | TEXT NOT NULL | Estimated symptom onset `t0` UTC |
| `onset_source` | TEXT NOT NULL | Enum: `sli_rate5m`, `service_red`, `alert_starts_at` |
| `topology_source` | TEXT NOT NULL | Enum: `runtime_graph`, `merged`, `static_fallback` |
| `top_suspect_service` | TEXT NULL | Null when `no_correlated_change` |
| `top_suspect_version` | TEXT NULL | Null when `no_correlated_change` |
| `top_score` | REAL NULL | Max candidate score in `[0.0, 1.0]` |
| `latency_ms` | INTEGER NOT NULL | Total evaluation time in milliseconds |
| `created_at` | TEXT NOT NULL | UTC timestamp |

Index: `(env, created_at DESC)`, `(incident_id)`.

### `correlation_candidates`

Ranked candidate change events scored for a verdict.

| Column | Type | Rules |
| --- | --- | --- |
| `verdict_id` | TEXT NOT NULL | FK → `correlation_verdicts.verdict_id` |
| `rank` | INTEGER NOT NULL | 1-based deterministic rank |
| `event_id` | TEXT NOT NULL | FK → `change_events.event_id` |
| `service` | TEXT NOT NULL | Candidate service |
| `version` | TEXT NOT NULL | Candidate image tag |
| `revision` | TEXT NOT NULL | Candidate gitops revision |
| `change_type` | TEXT NOT NULL | `image_deploy`, `config_sync`, `rollback` |
| `deployed_at` | TEXT NOT NULL | Arrival UTC timestamp |
| `post_onset` | INTEGER NOT NULL | `1` if `deployed_at > onset_at + 60s`, else `0` |
| `total_score` | REAL NOT NULL | Weighted score in `[0.0, 1.0]` |
| `score_time` | REAL NOT NULL | Sub-score in `[0.0, 1.0]` (weight `0.35`) |
| `score_graph` | REAL NOT NULL | Sub-score in `[0.0, 1.0]` (weight `0.35`) |
| `score_logs` | REAL NOT NULL | Sub-score in `[0.0, 1.0]` (weight `0.30`) |
| `new_error_templates` | INTEGER NOT NULL | Count of new `error` templates on `(service, version)` |
| `spiking_templates` | INTEGER NOT NULL | Count of spiking `error`/`warning` templates |
| `reasons_json` | TEXT NOT NULL | JSON array of plain-language factor strings |

Primary key: `(verdict_id, rank)`.

---

## 2. Prometheus Metrics (`/metrics`, Low Cardinality Only)

| Metric | Type | Labels | Purpose |
| --- | --- | --- | --- |
| `log_templates_new_total` | Counter | `service`, `env`, `level` | New Drain3 templates discovered (`T124` contract) |
| `log_templates_spiking_total` | Counter | `service`, `env`, `level` | Existing templates flagged spiking ($\ge 5\times$ prior release rate) |
| `log_templates_mined_lines_total` | Counter | `service`, `env` | Total log lines processed after redaction |
| `change_correlations_total` | Counter | `env`, `alertname`, `verdict` | Correlation outcomes (`correlated`, `no_correlated_change`, `degraded`) |
| `change_correlation_duration_seconds` | Histogram | `env` | Latency of alert correlation evaluation (`SC-001`) |
| `correlator_miner_last_success_timestamp_seconds` | Gauge | — | Freshness monitor for background Drain3 loop |

No `template_id`, `version`, `revision`, `order_id`, or `alert_fingerprint` labels are allowed on any Prometheus metric.

---

## 3. Observability Outputs (Loki & Grafana)

### Loki structured verdict log line

Emitted by `correlator` to stdout (scraped by Alloy) as JSON:

```json
{
  "level": "info",
  "event": "correlation_verdict",
  "verdict_id": "0194...",
  "incident_id": "a1b2c3...",
  "env": "sv-dev",
  "alert_name": "CheckoutAvailabilityFastBurn",
  "verdict": "correlated",
  "onset_at": "2026-12-22T18:04:30Z",
  "onset_source": "sli_rate5m",
  "topology_source": "merged",
  "top_suspect_service": "payments",
  "top_suspect_version": "442d248",
  "top_score": 0.87,
  "abstention_threshold": 0.40,
  "ranker_config_hash": "sha256:...",
  "latency_ms": 142
}
```

### Grafana annotation (`POST /api/annotations`)

- **text**: concise human summary (`"Correlated CheckoutAvailabilityFastBurn (sv-dev): payments@442d248 (score 0.87, onset 18:04:30Z)"` or `"No correlated change for CheckoutAvailabilityFastBurn (sv-dev) (max score 0.21 < 0.40)"`).
- **time**: `onset_at` epoch milliseconds (aligns the marker with symptom start, not alert lag).
- **tags**: `["correlation", "env:<env>", "alert:<alert_name>", "verdict:<verdict>"]` plus `"suspect:<service>:<version>"` when correlated.

---

## 4. Failure Lab Entities (`contracts/evidence-bundle.schema.json`)

- **ScenarioLabel**: pre-registered before fault injection (`scenario_id`, `split` ∈ `{tuning, held_out}`, `category` ∈ `{direct_bad_image, downstream_bad_image, config_sync, multi_deploy_distraction, non_change_no_deploy, non_change_with_prior_deploy, post_onset_rollback, benign_deploy_no_alert}`, `fault_window`, `expected_culprit_service`, `expected_culprit_version`, `expected_alert`, `rubric`).
- **EvidenceBundle**: self-contained JSON snapshot capturing the alert payload, candidate `change_events`, SLI/RED Prometheus series samples, topology edges, and redacted `log_templates` so `correlator score` reproduces the published scorecard offline without a running cluster.
