# Sprint 6 Spikes

Spikes run before the Sprint 6 tickets that depend on them change the live lab. Per-container spikes run on the lab host as the lab account (`bot`), one memory-capped throwaway container at a time against `~/sv-spikes/` (avoiding a second Kind cluster alongside the live 12 GB VM).

## Live `monitoring` baseline (measured read-only, 2026-12-20 UTC)

Cluster `sorted-vintage` up 8 hours (rebuilt cleanly by Sprint 5 drill build 88):

| Component | Image | `runAsUser:runAsGroup` / `fsGroup` | PVC |
| --- | --- | --- | --- |
| Prometheus | `quay.io/prometheus/prometheus:v3.15.1-distroless` | `1000:2000` / `2000` | `8Gi` (`standard`) |
| Alertmanager | `quay.io/prometheus/alertmanager:v0.34.2` | `1000:2000` / `2000` | `1Gi` (`standard`) |
| Loki | `docker.io/grafana/loki:3.6.11` | `10001:10001` / `10001` | `5Gi` (`standard`) |
| Tempo | `docker.io/grafana/tempo:2.9.0` | `10001:10001` / `10001` | `5Gi` (`standard`) |
| Grafana | `docker.io/grafana/grafana:13.3.0-distroless` | `472:472` / `472` | `2Gi` (`standard`) |

- Total pod working set: **`8.57 GiB` now**, **`8.95 GiB` 24h p95** (below the `10.0 GiB` trigger).
- Tempo working set: **`173.8 MiB` now**, **`827.4 MiB` 24h max** of `1,280 MiB` limit (**`452.6 MiB` headroom**).
- `traces_service_graph_request_total`: **empty** (Tempo `metrics_generator` not currently configured in `ConfigMap/tempo`).
- Lab host free disk: **`70 GiB`**.

## T201: Monitoring storage persistence on Docker Desktop `virtiofs` (Ticket 6.1)

**Primitives PASS** (2026-12-20 UTC), using the already-cached `python:3.12.16-slim-bookworm` container (`--rm --pull=never --memory 128m`) mounting `~/sv-spikes/t201-virtiofs/{prom,loki,grafana}` on the same Docker Desktop `virtiofs` share that backs `~/sv-data` (`/var/lab-data`). No images were pulled.

| Check | UID:GID | Result |
| --- | --- | --- |
| `mmap` R/W + `msync` + `flock` + `lockf` | `1000:2000` (Prometheus, Alertmanager) | **PASS** |
| Atomic `os.replace` + hardlink + directory `fsync` | `1000:2000` (TSDB compaction, nflog) | **PASS** |
| `mmap` R/W + `msync` + `flock` | `10001:10001` (Loki, Tempo) | **PASS** |
| SQLite `WAL` concurrent write + read, restart container #2, `PRAGMA integrity_check` | `472:472` (Grafana) | **PASS** (`ok`, row persisted) |
| SQLite `DELETE` mode write + `PRAGMA integrity_check` | `472:472` (Grafana fallback) | **PASS** (`ok`) |

**Caveat:** Kind's `containerd` discards unpacked tar layers (`ctr -n k8s.io images export` fails with `content digest ... not found`), so we verified the underlying POSIX/TSDB/SQLite primitives rather than pulling the 5 monitoring images into outer Docker. Real binary WAL replay on `/var/lab-data/monitoring/*` will be verified directly during the `T207` cutover PR (where the cluster already holds all 5 images).

## T202: Tempo `metricsGenerator` (`service_graphs`) memory headroom (Ticket 6.1)

**Pass** (live trial below). Baseline, 2026-12-20 UTC:

- Live `ConfigMap/tempo` has no `metrics_generator` section, and `traces_service_graph_request_total` is empty in Prometheus.
- Tempo `2.9.0` (chart `1.24.4`) peaked at **`827.4 MiB`** over 24h under its `1,280 MiB` limit (`452.6 MiB` headroom), and total cluster pod p95 is **`8.95 GiB`** (`1.05 GiB` below the `10.0 GiB` trigger).
- Because `tempo:2.9.0` is not in outer Docker (no network pull run), measure the exact RSS delta after enabling `metrics_generator` (`service-graphs`) inside `gitops/platform/observability/application.yaml` (or keep the static fallback dependency graph primary in `T219` if Tempo nears `1,100 MiB`).

### Live trial and Memory Checkpoint 5 (T202, T211, T240): pass, 2026-12-25 UTC

`service-graphs` and Prometheus's remote-write receiver have been on since 2026-12-22 02:38 UTC (gitops #164). The 24 hours count from 02:44 UTC, after the restart settled, with the lab's baseline traffic and `correlator-dev` running. The check ran late, on 2026-12-25 00:46 UTC, so it also covers the 70 hours up to then. Every minute has data in both windows.

| | Limit for a pass | 24 h | 70 h |
| --- | --- | --- | --- |
| All pods, p95 | 10 GiB | **9.32 GiB** | 9.31 GiB |
| All pods, peak | | 9.62 GiB | 9.62 GiB |
| Tempo working set, peak | 1,100 MiB | **845 MiB** | 996 MiB |
| Prometheus working set, peak | no OOM kill (1,024 MiB) | 857 MiB | 857 MiB |
| Restarts and OOM kills | 0 for Tempo and Prometheus | 0 | 0 |

- **Before the trial** the pods' p95 was 9.26 GiB and Tempo's peak 996 MiB, so the service graph has no clear cost. It adds 276 series.
- **0.68 GiB is left below the trigger.** The log miner was still off (`LOKI_URL` not set), so its memory is not in these figures.
- **Paging went up after the 24 hours, cause not found.** From about 2026-12-23 15:00 UTC the node's major page faults rose from about 50-110 to 350-1,070 a second, with peaks every 30 minutes, and disk reads from about 160 to 250-370 MB/s. `NodeMemoryMajorPagesFaults` fires on and off. Nothing was deployed then and nothing else runs in Docker on the host. Available memory did not fall (about 2.4 GiB). Containers account for about 125 faults a second, the Kyverno background controller for 70 of them (limit 128 MiB). It began 36 hours into the trial, so the trial is not ruled out as a cause.
- **A false critical alert:** `AlertmanagerClusterCrashlooping` fired on 2026-12-24, but Alertmanager did not restart. Its reported start time moved, and so did the node's boot time (27 changes in 36 hours), which points at the VM's clock being adjusted.

## T203: `drain3==0.9.11` dependency check, redaction and benchmark (Ticket 6.1)

**Pass**, 2026-12-20 UTC. Run offline on the workstation inside an isolated scratch venv (`spikes/t203/.venv`, outside git) using `drain3==0.9.11` (Apache 2.0, released 2022-07-16), `tools/explainer/explainer/redact.py`, 188 saved `sv-dev` log lines (`spikes/t126/evidence2-*.json`), a 5,000-line multi-release corpus, and **500 live `sv-dev` log lines pulled read-only from Loki**.

### Pinned packages and OSV advisory check

Queried `https://api.osv.dev/v1/querybatch` for every installed package in the scratch venv:

| Package | Version | Wheel / source size | OSV advisories |
| --- | --- | --- | --- |
| `drain3` | `0.9.11` | 27 KB sdist (24 KB wheel) | 0 |
| `cachetools` | `4.2.1` | 12 KB wheel | 0 |
| `jsonpickle` | `1.5.1` | 37 KB wheel | 0 |

`templates/service-fastapi/template/requirements*.txt` does not currently pin `cachetools` or `jsonpickle`, so there are no dependency conflicts.

### Clustering, throughput and memory (`sim_th=0.4, depth=4, max_children=100, max_clusters=1024`)

| Run | Input | Clusters | Wall time | Throughput | `tracemalloc` peak | Max RSS |
| --- | --- | --- | --- | --- | --- | --- |
| Saved `sv-dev`, unmasked | 188 lines | 40 | — | — | — | — |
| Saved `sv-dev`, redacted + masked | 188 lines | 37 | — | — | — | — |
| Synthetic v1+v2, unmasked | 5,000 lines | 8 | 0.043 s | 115,959 lines/s | 11.7 KiB | 29.4 MiB |
| Synthetic v1+v2, redacted + masked | 5,000 lines | 8 | 0.162 s | 30,879 lines/s | 12.8 KiB | 29.5 MiB |
| **Live `sv-dev` Loki** (`bff` 449, `payments` 22, `orders` 11, others 18) | **500 lines** | **29** | **0.0505 s** | **9,901 lines/s** | **47.9 KiB** | **28.4 MiB** |

Masking rules applied after `redact()`: `<UUID>`, `<STRIPE_ID>` (`pi_|evt_|acct_|ch_|cs_`), `<ISO_TS>`, and `<HEX>` (16–64 hex chars).

### Key checks and design notes for `T212`–`T215`

- **Secret/PII redaction:** **0 of 10** planted patterns leaked into Drain3 templates or SQLite rows (`whsec_`, `sk_test_`, `rk_live_`, `pk_test_`, PaymentIntent client secret, `Bearer`, JWT, JSON password, `token=`, email); **500 of 500** live `sv-dev` Loki lines passed `assert_clean()`.
- **Parse JSON before Drain3 (new finding from live Loki):** live `sv-dev` lines are raw JSON (`{"timestamp": ..., "level": ..., "service": ..., "env": ..., "trace_id": ..., "span_id": ..., "message": ...}`). Feeding the full JSON string caused Drain3 to spend parse-tree depth on `timestamp`/`trace_id`/`span_id`, collapsing distinct `bff` messages into `"message": <*> <*> <*>`. In `miner.py` (`T214`), JSON-parse first, redact the extracted `message` (plus error/exception fields), and feed only that message to Drain3.
- **New and spiking detection:** the novel `v2` error path was flagged `new` (`v1=0`, `v2=150` across two token-length variants), and the baseline warning template jumped `v1=50 -> v2=250` (5x) and was flagged `spiking`.
- **Token-length splitting observed:** `"password": "[REDACTED]"` produces 2 whitespace tokens while `ctx=[REDACTED_STRIPE_KEY]` produces 1, splitting the same planted error into 2 clusters. Keep `sim_th` / `depth` tunable during `T228`.
- **Avoid `jsonpickle.decode` on load:** persist templates and per-release counts in `correlator`'s SQLite tables (`data-model.md`) and rebuild Drain3's in-memory clusters from stored templates on startup (`persistence_handler=None`), eliminating any `jsonpickle` deserialization surface.
- **Headroom:** processing 5,000 lines took **0.162 s** and **29.5 MiB** total Python process RSS (live Loki 500 lines: **0.0505 s**, **28.4 MiB** RSS), fitting well inside `correlator`'s `256Mi` container limit.

## T213: What real deploy events carry, and how Loki pages (Ticket 6.3)

**Done**, 2026-12-22 UTC, read-only: live Loki, Argo CD's Application history, and the deploy events saved with Sprint 4's incidents (`spikes/t126/evidence2-*.json`, outside git).

### A self-heal carries the newer revision, so it looks like a config change

Research R4 left this open. Loki has no self-heal since its history restarted on 2026-12-21, so the evidence is Sprint 4's incidents 2, 3 and 4 (2026-12-01), where a stopped service was restored by self-heal:

| Service restored | Last gitops change to that service | Revision in the self-heal's event | What that revision changed |
| --- | --- | --- | --- |
| `payments` | `c9c8b39` | `2cc51e4` | only `bff`'s image tag |
| `notifications` | `24c0a4a` | `2cc51e4` | only `bff`'s image tag |
| `stripe-forwarder` | `567e7f3` | `2cc51e4` | only `bff`'s image tag |

- **Result:** 3 of 3 carried the newest commit in the gitops repository, which had not touched the service. The version is unchanged and the revision is new, so the classifier stores a `config_sync`.
- **Same-revision self-heals never reach Loki:** the notification is sent once per revision (`oncePer` in `argocd-notifications-cm.yaml`). The "same version and revision" rule is a safeguard, not what filters self-heals.
- **Effect on verdicts:** a self-heal that ends a fault arrives after onset, so it cannot be the top suspect. A self-heal of a healthy service inside the lookback window can be a false `config_sync` candidate. `--git-repo` can tell the two apart offline; the live service cannot.

### Other limits of the event stream

- **The first event for a service is its baseline, never a candidate.** Since 2026-12-21, only `correlator` and `platform` have sent one. The first deploy of `payments`, `orders`, `listings`, `bff` or `notifications` after `correlator` starts reading will therefore not be blamed. **Before `T228`, each service in a scenario needs an earlier event stored.**
- **A chart app's config change sends no event** if the chart version stays the same: gitops #164 changed Tempo and Prometheus, and only `platform` sent one.
- **An app with no running image** (prod at 0 replicas, `platform`) reports the gitops commit as its version. The classifier treats those as `config_sync`, and does not call the same image coming back a `rollback`.

### Loki leaves out lines when an answer is cut at the limit

Paging `sv-dev` (19,906 lines in 30 minutes) by starting each page where the last one ended lost 1 to 3 lines. A page cut at the limit can lack a line from up to 1.6 s before its own end, if that line reached Loki out of order. `sources.py` never uses a cut answer: it halves the time window until the answer is whole.

| Page size | Lines lost, paging from the last line | Lines lost, halving the window |
| --- | --- | --- |
| 499 | 3 | 0 |
| 700 | 1 | 0 |
| 1,000 | 1 | 0 |

- **For `T214`:** lines reach Loki 1 to 2 s after their own timestamp, so the miner must stop reading a little before now, or it will skip them for good.
- `tools/explainer`'s `loki_all` pages the old way (5,000 lines a page), so it can lose lines too. Not fixed.
