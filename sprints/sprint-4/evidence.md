# Sprint 4: evidence

Measured results for Sprint 4's acceptance checks. Tasks.md files evidence under `sprints/sprint-3/`; it is written here instead (sprint4.md, decisions carried in).

## T126: AI incident explainer scorecard, 2026-12-01 and 2026-12-02

The explainer (app repo, `tools/explainer`) takes an order ID, gathers that order's evidence read-only from Loki and Tempo, redacts secrets, and asks a local model for a short explanation that cites its evidence. This is how well it did, **misses included**.

### The rules, fixed before any scored run

- **Five incidents caused on purpose in `sv-dev`** (prod untouched), the five the ticket names. Each one's expected cause and the meaning of right, partly right and wrong were written down **before** the incident was caused and before any run.
- **One run per incident per design**, scored against that label. Richard confirmed every score.
- **Right** means it names the labelled cause, citing evidence. **Partly right** means it finds the failure but gives the wrong reason, or names the cause but misreads the outcome. **Wrong** means anything else, including "not enough evidence" when there was a cause, or no answer within **120 s**. The soft target is 60 s.
- **The design is frozen before scoring**, and its files are recorded by hash. Each change between rounds is generic (it would help any incident), is written down before any code, and leaves the labels unchanged.
- **A practice incident**, used for tuning, is kept apart from the five. In round 2 it is re-run as a regression check.

### The model

Local only, through Ollama on the workstation (16 GB), no tools, temperature 0, 8K context, thinking off, and JSON answers with the claims first. Each candidate got 3 runs on the practice incident's saved evidence, with the v1 design:

| Model | Download | Practice incident | Time, first run | Model memory |
| --- | --- | --- | --- | --- |
| **qwen3.5:4b** (chosen) | 4.0 GB, Apache 2.0 | right ×3 | 18.8 s (8.4–8.7 s with a cached prompt) | about 4.3 GB |
| gemma4:e4b-it-qat | 6.1 GB, Apache 2.0 | right ×3, but hedged ("possibly", medium confidence) | 23.3 s | about 4.3 GB (process memory; Ollama reports weights differently for this runner) |
| qwen3.5:9b | 7.2 GB, Apache 2.0 | wrong ×3 (no answer within 120 s) | timeout | 7.6–7.9 GB, about 3 GB of swap in use |

Earlier, on the first spike design: `llama3.2:3b` was wrong twice and `qwen2.5:7b` was partly right at about 60 s. The 9B didn't fail on reasoning or memory: it kept adding claims and never reached its conclusion. A cap on the claims list is a candidate fix for later. Bigger was not better on this design.

### The incidents

| # | Incident, and how it was caused | Expected cause (from the label) |
| --- | --- | --- |
| Practice | The Stripe webhook signing secret in `sv-dev` was wrong for 1 min 49 s (restored exactly) | Payments refused Stripe's webhook (signature verification), so the order sat unpaid until reconciliation paid it 6 min 49 s later |
| 1 | A declined card: the traffic generator pays 10% of checkouts with Stripe's declining test card | The card was declined; the order failed with no system fault |
| 2 | Payments scaled to 0 with `kubectl`; Argo CD self-heal restored it in about 14 s | Payments could not be reached, so the checkout failed at once (`ConnectError`) |
| 3 | Notifications scaled to 0 for 3 min 43 s (Argo CD's application controller paused, then restored) | The order was paid normally, but its emails waited in RabbitMQ and went out 3 min 12 s late |
| 4 | The Stripe forwarder stopped for about 70 s (same method) | Stripe's payment event never reached Payments; reconciliation paid the order 6 min 33 s late |
| 5 | A bad deploy: gitops #92 pointed dev Orders at `http://payments-v2`, and #93 reverted it after about 4 min | The deploy gave Orders a Payments address that doesn't exist, so the checkout failed |

### v1: the frozen first design

Evidence was the order's log lines (keeping a fixed list of fields), warnings nearby, Argo CD deploy events and traces. Computed facts: checkout-to-paid time against a 24 h baseline, the order's longest silence, and the warnings and deploys inside it.

| # | Score | Time | Prompt tokens | Model memory | What it said |
| --- | --- | --- | --- | --- | --- |
| Practice | right ×3 | 18.8 s | 3,372 | 4.3 GB | The signature failure delayed payment by 6 min 49 s; recovered |
| 1 | partly right | 14.2 s | 2,878 | 4.32 GB | The payment failed, but the cause was "not enough evidence" (it never said declined) |
| 2 | partly right | 25.0 s | 999 | 4.26 GB | A `ConnectError` reaching Payments, but blamed a "notifications deploy" (really the Argo CD restore) |
| 3 | **wrong** | 36.3 s | 2,884 | 4.32 GB | Saw the 3-minute silence but said "the order experienced no issues" |
| 4 | partly right | 20.8 s | 3,305 | 4.33 GB | A 6 min 33 s delay against a 2.4 s median, but blamed a deploy and nearby Payments timeouts |
| 5 | partly right | 12.0 s | 1,060 | 4.26 GB | Couldn't reach Payments, but blamed a routine warning and ignored the deploy |

**Scored incidents: 0 right, 4 partly right, 1 wrong.** Every answer came within the 60 s target, with no invented citations.

**Every miss traced to evidence the collector dropped:**
- It kept a fixed list of log fields, so a payment event's `type`, its `event_id` (which shows reconciliation) and a deploy's app and revision never reached the model. Deploys appeared only as the word `deployed`.
- Nothing said emails normally go out within a second.
- Services stopping and starting weren't collected.

### Round 2: collector fixes, same labels

These fixes were written down before any code. Each is generic:
- keep every log field except noise;
- deploys name the app, service and revision;
- service start/stop lines, with a fact for any time a service had **no running pod**;
- a second baseline, paid to first email;
- a fact saying whether Payments learned the outcome **from a Stripe webhook or from reconciliation**;
- each deploy's timing relative to the first error;
- how often each warning was seen in the previous 24 h;
- two prompt rules: a deploy is a likely cause only if it came first and changed a service involved; frequent warnings are routine.

Evidence was gathered again **as of the moment v1 captured it**, so no later log lines leaked in.

| # | v1 | Round 2 | Time | Prompt tokens | What changed in the answer |
| --- | --- | --- | --- | --- | --- |
| Practice | right ×3 | **partly right** (regression) | 23.0 s | 4,101 | Saw that no webhook delivered the payment and that reconciliation did, but blamed a Payments restart (the fix rolling out) and never named the signature error |
| 1 | partly right | partly right | 20.0 s | 3,349 | Same: no log line anywhere says *declined* (the decline code isn't logged) |
| 2 | partly right | partly right | 14.8 s | 1,675 | "Payments was down during the checkout", but blamed a Payments deploy (the restore) for the downtime |
| 3 | wrong | **partly right** | 24.1 s | 4,257 | A claim now says the first email was 3 min late because Notifications was down; its likely cause still blamed a deploy |
| 4 | partly right | **right** | 20.6 s | 4,074 | The webhook was never delivered and reconciliation applied the payment later; recovered |
| 5 | partly right | **right** | 12.6 s | 1,434 | Tied the `ConnectError` to the Orders deploy 1 min 39 s earlier |

**Scored incidents: 2 right, 3 partly right, 0 wrong**, all within 60 s and with no invented citations. Model memory wasn't recorded for each round-2 run. A rerun through the finished tool, on incident 4, gave the same answer in 22.0 s with the model at 4.36 GB.

### What's still wrong (known limitations)

- **A restore looks like a change.** Three of round 2's misses blamed a "deploy" that was really Argo CD self-heal restoring a service. In the logs it carries the same revision and the same `deployed` message as a real change. The fix is to mark a sync that changed no revision as a re-sync.
- **"Declined" isn't in any log line.** Stripe's decline code lives only in the database and on the buyer's page. Payments and Orders should log it.
- **One regression.** Round 2's extra start/stop lines drew the practice incident's answer toward a restart that was actually the fix.
- **Five incidents is a small sample**, and every fix was learned from these same incidents. The fixes are generic and the labels never changed, but a fresh set of incidents is the real test.
- **Order IDs only:** explaining a firing alert isn't built yet.

### Safety checks (tests in `tools/explainer`, run in CI)

- **Redaction:** one fake value of each kind (webhook secret, Stripe secret, restricted and publishable keys, PaymentIntent client secret, JWT, bearer token, password and token fields, email) is planted in the evidence. None reaches the prompt or a saved file, even when the model echoes one back. The prompt is checked again just before it's sent.
- **Read-only:** the only requests allowed are GETs to loopback addresses and `POST /api/chat` to the local Ollama. Anything else is refused before a connection opens. The lab is reached only through the session's loopback SSH tunnel, so nothing leaves the two machines.
- **Same as scored:** the tool builds prompts identical byte for byte to the round-2 design for all six saved orders.
- **Cost:** $0 (a local model).

## T081: a vulnerable base image cannot ship, 2026-12-04

Brought back from Ticket 4.5 at the Dec 3 pace check (ahead).

- **How:** a throwaway branch pinned Notifications' base image back from `python:3.12.16-slim-bookworm` to `python:3.12.0-slim-bookworm` (Debian 12.2, October 2023), with no other change. Draft app #38, titled do not merge; only Notifications built.
- **Result:** `Trivy (fail on critical)` failed the `build notifications` job: **13 critical findings, all with fixes available** (the gate uses `ignore-unfixed`), in the Debian 12.2 packages: `libexpat1` (CVE-2024-45491, CVE-2024-45492), Kerberos (`libkrb5-3` and its libraries, CVE-2024-37371), `libssl3`/`openssl`, `libgnutls30` and `perl-base`. The Python packages in the image had none.
- **Nothing published:** "Log in to GHCR" and "Push" were skipped. GHCR answers 404 for the scanned tag (`33cdb830…`, the PR's merge commit) and 200 for Notifications' current dev tag, the control.
- **What this proves, and what it doesn't:** on a pull request the push steps never run anyway. What stops a vulnerable image on `main` is that the Trivy step comes before "Push" in the same job, so a failure ends the job first. A merge to `main` was not tried, on purpose.
- **Closed** unmerged and the branch deleted on 2026-12-04.

Found on the way (build run 47247549683, five attempts):
- **The SonarCloud token stopped working** (HTTP 403 on every build since Dec 2) because the organization's 14-day Team trial had ended. Richard moved the organization to the Free plan (unlimited public projects, `main` and pull requests to `main`) and set a new 60-day token, which expires about 2027-02-01. Every app build was blocked until then, deploys included.
- **A flaky Notifications test**, `test_a_missing_queue_is_retried_not_fatal`, timed out once (attempt 4) and passed in the other four.

## T082: rolling back a prod promotion by `git revert`, 2026-12-04

- **The promotion first:** the promote workflow opened gitops #102, copying the BFF's dev tag `11337ca` into the prod overlay (prod had run the Nov 10 stub `c06b578`). Richard approved prod-gate; it merged on its own at 03:08:43 UTC and both new pods were serving 58 s later. That 58 s is not a fair number: Argo CD was asked to refresh by hand. Prod's `/` changed from the stub's 401 to the home page, search answered 200, and the BFF logged no errors.
- **The rollback:** gitops #103, a `git revert` of #102 back to `c06b578`, through the same gate. No manual refresh this time, so the time is what an unattended rollback takes.

| Step | Time (UTC) | After merge |
| --- | --- | --- |
| Rollback PR opened | 03:10:08 | |
| Approved in prod-gate and squash-merged (Richard) | 03:14:11 | 0 s |
| Argo CD syncs `bff-prod` (operation start) | 03:16:06 | 1 min 55 s |
| First pod on `c06b578` ready | 03:16:18 | 2 min 7 s |
| Prod first answers as the old version (`/` → 401) | 03:16:23 | 2 min 12 s |
| Rollout complete, both pods on `c06b578` | 03:16:29 | **2 min 18 s** |

- **Result: 2 min 18 s from merge to prod running the previous version.** Most of it (1 min 55 s) is Argo CD polling Git; the swap itself took 23 s. A webhook from GitHub would remove the wait, but the lab takes no inbound traffic, so polling is the cost of a closed lab. The human part (approval and merge) took 4 min 3 s.
- **One request failed during the swap:** of six requests right after the rollout, one got a 504, as the last new-version pod was being stopped. The BFF's Deployment has no `preStop` delay, so a pod can stop before the ingress stops sending to it. A short `preStop` sleep is the usual fix; it goes with the rest of Ticket 4.5.
- Timestamps from a watcher polling every 2 s, checked against Argo CD's operation state and the pods' own creation and Ready times. Prod's BFF stays on `c06b578` after the drill.
