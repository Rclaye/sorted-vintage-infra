# Sprint 4 Retrospective: Operate It, Then Gate 1

> **Draft, 2026-12-03.** Sprint 4 runs to 2026-12-10, when Gate 1 is published. This is filled in at close: the publication, the Jenkins verify run, Tempo's next day, and anything brought back from Sprint 5.

Sprint 4 started on 2026-11-19 to make the marketplace something that is operated, not just built. Ticket 4.1 (rebuild from Git) was done by 2026-11-20, then nothing moved for ten days. On 2026-11-30 the sprint was rescoped around the first publication: traffic, logs and following one purchase, plus a new ticket that puts AI inside the product, an incident explainer running on a local model. By the first pace check (2026-12-03, expecting only Ticket 4.2) every ticket in scope was done except the publication itself.

## What Was Built

| Ticket | What | Where |
| --- | --- | --- |
| 4.1 | Postgres restore mode as a committed file per environment; the `rebuild-drill` Jenkins stage; the rebuild runbook; empty host to a working purchase in 24 min 2 s (SC-004), restart healthy in 74 s (SC-008) | gitops #72–#79, infra #61–#67 |
| 4.2 | 50 synthetic buyers; a headless Locust generator on a 120-minute daily curve in dev, buying, declining and leaving checkouts unpaid; prod at rate 0 | infra #69, app #30, gitops #80–#82 |
| 4.3 | Grafana Alloy shipping every lab namespace's logs to Loki through the Kubernetes API (no host mount), `order_id` and `trace_id` as structured metadata, secrets redacted at the shipper | gitops #83, app #31 |
| 4.4 (core) | One purchase is one trace across all five services (T084); Grafana links logs and traces both ways; Argo CD deploy markers in Grafana and Loki; the checkout-path dashboard; `docs/slo.md` and its dashboard row | app #32, infra #70, #74, #77, gitops #85, #86, #97, #98 |
| 4.8 | The AI incident explainer (`tools/explainer`): an order's evidence from Loki and Tempo, redacted, explained by `qwen3.5:4b` through Ollama on the workstation, every claim cited; scored on five labelled incidents, misses published | app #36, infra #75 |
| 4.5 (T081, T082, T122 to Audit) | A vulnerable base image fails Trivy and publishes nothing (13 critical findings on Debian 12.2, push skipped); the BFF promoted to prod and rolled back by `git revert` through prod-gate in 2 min 18 s from merge; every image built on `main` signed by cosign keyless signing with its SPDX SBOM attested, and Kyverno checking both at admission in Audit | app #38 (closed, by design), #39, gitops #102, #103, #111 |
| 4.7 (so far) | `verify_sprint4.sh`; ADRs 0003 to 0005; the front-door README and the case study | infra #78–#80, app #37, gitops #99, #101 |

Fixes found on the way: Keycloak tokens expiring mid-checkout (app #33), Stripe's slow PaymentIntent creates and abandoned PaymentIntents (app #35), Listings out of memory under the T058 burst (gitops #99), Tempo's restart loop (gitops #100).

## Verification

- **`verify_sprint4.sh` passes from the workstation** (2026-12-02 23:47 UTC, 2 min 16 s): Sprints 1 to 3 first, then traffic, memory, logs by `order_id`, redaction, deploy events, one trace across five services, the Grafana links and dashboard, SC-002 (checkout p95 0.64 s), the trace test and the explainer's tests. The Jenkins run (`MINI=local`) is still to be checked.
- **The explainer's scorecard:** v1 0 right, 4 partly right, 1 wrong; round 2, after generic collector fixes written down before any code, 2 right, 3 partly right, 0 wrong. Every answer within 60 s, no invented citations, $0.
- Details and evidence per check are in [docs/verification-log.md](../../docs/verification-log.md#sprint-4) and [evidence.md](evidence.md).

## Memory: Checkpoints 2 and 3

Measured on 2026-12-02 with traffic and the log shipper both running, the same way as checkpoint 1.

| | Checkpoint 1 (2026-11-18) | Checkpoints 2 and 3 (2026-12-02) |
| --- | --- | --- |
| Pods, 24-hour median / 95th percentile | 8.18 / 8.56 GiB | 8.65 / 9.06 GiB |
| Pods, 24-hour peak | 8.80 GiB | 9.24 GiB |
| Node container, `docker stats` | 9.17 of 11.91 GiB | 9.29 of 11.91 GiB |
| Lab host memory free | 56% | 59% |

- **The 95th percentile is 9.06 GiB, under the 10 GiB trigger:** no lever pulled. The generator peaked at 66 MiB, Alloy and Loki together about 495 MiB.
- The platform layer is the cost: about 6.8 GiB outside `sv-dev` and `sv-prod`, against 2.2 GiB for both environments (ADR-0004). `kube-apiserver` grew to about 1.7 GiB, likely partly Alloy reading logs through the API.
- Only 226 of 288 five-minute samples exist for the day: see the lab host's sleep below.

## What Went Well

- **The rescope worked.** Cutting to what the publication needed, with pace checks said out loud, turned ten idle days into a sprint with everything but the publication done by the first pace check.
- **Labels before runs kept the AI honest.** Every incident's expected cause was written down before it was caused, the design was frozen by hash before scoring, and the fixes between rounds were written down before any code. The scorecard is believable because the misses are in it.
- **Every v1 miss traced to the evidence, not the model.** A fixed list of log fields dropped the payment event's type and the deploy's app; services stopping weren't collected. A 4B model with better evidence beat a 9B model with the same evidence.
- **Spikes before the lab, again:** the Alloy pipeline offline in a throwaway container, Locust smoke runs, and the model chosen on saved evidence before any incident was scored.
- **The checks found real problems.** The first `verify_sprint4.sh` run found Listings out of memory under T058's burst (546 checkouts answered 503); a trace check showed one purchase split into two traces at Stripe's webhook until context was carried through the inbox.

## What Did Not

- **Ten days with nothing moving** (2026-11-20 to 11-30). The rescope fixed the plan, not the gap; pace checks are the guard now.
- **The lab host slept after one minute idle,** 393 times in one night, pausing the cluster and leaving gaps in Prometheus. Set to `sleep 0` and `powernap 0` on 2026-12-02. Add it to the lab host's setup so a rebuild of the host keeps it.
- **Tempo restarted 26 times before anyone looked.** The chart's 1 GiB memory ballast equalled the pod's limit, so garbage collection waited until the limit killed it. Raising the limit in November only delayed it. Nothing alerts on a platform pod's restarts: an alert on restarts in `monitoring` would have caught it in a day.
- **The checkout availability SLO's week is spent** (97.89% against 99%) by the Dec 1 token incident, until it leaves the window on Dec 8. The SLO was written after the incident, so the budget was gone on day one.
- **Deploy markers' first version marked every app on each gitops commit:** 77 false annotations in 25 minutes before gitops #86 made the trigger fire once per sync.
- **The SonarCloud trial ended silently.** The organization had been on a 14-day Team trial; when it ended the CI token was refused (HTTP 403) and every app build stopped at the scan, deploys included, unnoticed until T081's run. Now on the Free plan with a 60-day token (expires about 2027-02-01): renew it before then.
- **A flaky Notifications test** (`test_a_missing_queue_is_retried_not_fatal`) timed out once in five runs.
- **A spike file was overwritten** (the first `explain_v2.py`) by a new one of the same name. New spike files get new names.
- **SC-002 was polluted by the load test** the first time it was measured; it is now measured over the hour before Sprint 3's load test runs.

## Carried Into Sprint 5

- **The rest of Ticket 4.5:** the signature policy from Audit to Deny once prod's images are signed (each on its next promotion), and a `preStop` delay on the BFF (one 504 during T082's swap). T081 and T082 were brought back and passed on 2026-12-04; T122 reached Audit on 2026-12-08.
- **Sign the mirrored `stripe-cli` image, or keep it excepted:** `mirror.yml` copies Stripe's image into GHCR unsigned, so the signature policy leaves it out by name.
- **Ticket 4.6, a new service from the template** (T092, T093, SC-009).
- **The rest of 4.4:** per-service RED dashboards, SLO recording rules and burn-rate alerts.
- **The rest of 4.7:** T094 to T097 (SC-001, SC-002 at baseline, SC-007's outage drill, SC-010), T099 and T102, ADRs 0006 and 0007, and a rebuild drill with no hand steps.
- **The explainer's known limitations:** mark a sync that changed no revision as a re-sync (three round-2 misses blamed a restore), have Payments and Orders log Stripe's decline code, explain a firing alert as well as an order, and score it again on fresh incidents.
- **An alert on platform pods restarting** (the Tempo lesson).
- **Fix the flaky Notifications test** and renew the SonarCloud token before about 2027-02-01.
