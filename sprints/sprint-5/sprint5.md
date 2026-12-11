Sorted Vintage — Sprint 5 Actionable Engineering Specification
Document Status: **Draft for Richard to edit, 2026-12-11.** Scope, dates and pace checks are proposals until he agrees them.
Target Release: Sprint 5, Finish Project 1 (proposed Dec 14, 2026 – Jan 4, 2027)
Author: Platform Engineering
Source: [sprint4_retro.md](../sprint-4/sprint4_retro.md) "Carried Into Sprint 5"; specs/001-marketplace-local-cloud/tasks.md (T087, T090, T092–T097, T099, T101, T102, T122, T123); the open checks in [docs/verification-log.md](../../docs/verification-log.md#open-checks)

1. Executive Summary & Sprint 5 Objective

Sprint 4 closed on 2026-12-11 with Gate 1 published on the planned day and 108 of 126 tasks done. What it left is mostly half-finished work: images are signed but prod still runs unsigned ones, so the signature check can only report; the platform measures itself but nothing alerts; and three of the spec's success criteria (SC-001, SC-007, SC-009) and one policy proof (SC-010) have never been timed. Sprint 5 finishes Project 1 so Project 2 starts on a platform that enforces, alerts and has every success criterion measured.

Sprint Objective
`verify_sprint5.sh` is green from the workstation and in Jenkins, running `verify_sprint4.sh` first; every app image running in sv-dev and sv-prod is signed and the signature check is in **Deny**; prod-gate covers every change that reaches prod, `base/` included; a fault in dev fires a fast-burn alert and it clears on recovery, timed; a new service goes from template to healthy in dev in under 30 minutes (SC-009); SC-001, SC-007 and SC-010 are timed or proven and recorded; a rebuild drill passes with no manual steps (SC-004).

Proposed scope

| Ticket | In this sprint | Rough days |
| --- | --- | --- |
| 5.1 Signed all the way to prod | In, first: prod promotions from signed builds, prod-gate covering `base/`, the signature check to Deny | 2.5 |
| 5.2 A lab that tells us | In: Jenkins agent reconnect and an offline alert, an alert on platform pods restarting, Tempo headroom, the clean rebuild drill | 2 |
| 5.3 Alerts that find problems (rest of 4.4) | In: per-service RED dashboards (T087), SLO recording rules and burn-rate alerts, a timed fault (T123) | 2.5 |
| 5.4 A new service from the template (was 4.6) | In: T092, T093, SC-009 | 2 |
| 5.5 Success criteria, measured (rest of 4.7) | In: T094–T097 (SC-001, SC-002 at baseline, SC-007, SC-010), ADRs 0006 and 0007 (T101), `verify_sprint5.sh` | 2.5 |
| 5.6 If time allows | Synthetic sellers (T090), explainer round 3, the Jenkins comparison (T099) and its article (T102) | |
| Deferred to Project 2 or later | Signing the mirrored `stripe-cli` image (it stays excepted by name); traffic in prod | |

About 11.5 days of work in three weeks that include the holidays. Richard to confirm the days he is working.

Pace checks (said out loud, ahead or behind, on each date)

| By | Expected done | If ahead | If behind |
| --- | --- | --- | --- |
| Dec 18 | 5.1 (prod signed, Deny on) and the Jenkins agent fixes from 5.2 | Start 5.3 early | Keep Deny for last in 5.1; move Tempo headroom to 5.6 |
| Dec 23 | 5.3 (a burn-rate alert fired and cleared, timed) and the clean rebuild drill | Bring in 5.6, synthetic sellers first | RED dashboards for checkout services only; the rest to Project 2 |
| Dec 30 | 5.4 (SC-009 timed) and half of 5.5 | Explainer round 3 | SC-001 and SC-002 move to the close; ADRs keep their slot |
| Jan 4 | 5.5 done, retro, ticks, lab map, handoff | | Close with what passed; the rest named in the retro |

Decisions carried in
- Order matters: 5.1 first, because prod promotions from signed builds unblock Deny and also measure the BFF's shutdown wait in a real prod swap.
- A spike before anything risky reaches the lab, recorded in `sprints/sprint-5/spikes.md`. Policies are tested in a throwaway namespace first (Ticket 4.5 showed how).
- Prod only changes through prod-gate with Richard's approval; the verify scripts only read prod.
- New dependencies and installs are asked for first, named, with where they go; pinned by commit, releases at least two weeks old.
- No Claude attribution in commits or PRs; no machine or account names in the repos.
- The SonarCloud token `SONAR_TOKEN` expires about 2027-02-01: renew it in this sprint, before builds start failing at the scan.

2. Lab Changes in Sprint 5

Measured at Sprint 4 close: pods' 24-hour 95th percentile 9.14 GiB (Jenkins build #64), trigger 10 GiB. **Memory checkpoint 4** comes after the prod promotions (5.1), and again after the template service (5.4).

| Added | Where | Memory |
| --- | --- | --- |
| Orders and Notifications running in prod (if promoted) | `sv-prod` | to be measured: dev runs both today, so checkpoint 4 can read their footprint there first |
| Burn-rate recording rules and alerts | Prometheus, `gitops/platform/observability/` | small |
| Per-service RED dashboards | Grafana, as code | none |
| Alerts on the Jenkins agent and platform pod restarts | Prometheus or Jenkins | small |
| The `hello` service from the template, removed after timing | `sv-dev` | to be measured while it runs |

If checkpoint 4 passes the trigger: keep Orders and Notifications in prod at 0 replicas and promote only what Deny needs.

3. Actionable Engineering Tickets & Implementation Specs

Ticket 5.1 — Signed All the Way to Prod (T122, the prod-gate gap)
Owner: Platform Engineer
Repos: gitops (`services/*/overlays/prod`, `policies/verify-image-signatures.yaml`, `.github/workflows/prod-gate.yml`), infra (verification log)
Story: As the platform owner, I know every app image running anywhere was built and signed by our pipeline on `main`, and nothing reaches prod without my approval.

Implementation Requirements:
- Promote the BFF, Listings and Payments to prod from their current signed dev builds with the promote workflow, one at a time, each through prod-gate. Decide with Richard whether Orders and Notifications go too (that turns on buying in prod, so prod needs its webhook settings checked first).
- During the BFF's promotion, send steady requests to prod through the ingress and count failures: the first measurement of the shutdown wait in prod.
- prod-gate: treat a change to anything that renders into a prod overlay as a prod change. Simplest form: render each service's prod overlay on the PR's base and head and compare; any difference needs approval. Test it with a PR that only changes a `base/` file.
- Deny: once Kyverno's log shows no `image verification failed` for an app image in sv-dev and sv-prod for a day, switch `validationActions` to `[Deny]` and `failurePolicy` to `Fail`, test in a throwaway namespace first (signed admitted, unsigned refused, `stripe-cli` and upstream images admitted), then through a PR.
- Decide what Deny does when Sigstore or GHCR cannot be reached, and write it into the policy's comment and the runbook.

Acceptance Criteria:
- Every app pod in sv-dev and sv-prod runs a signed image; Kyverno refuses an unsigned one with a clear message.
- A PR that changes only `services/<name>/base/` waits for approval in the `prod` environment.
- The BFF's prod swap is measured under load, with its failure count recorded.

Ticket 5.2 — A Lab That Tells Us
Owner: Platform Engineer
Repos: infra (`jenkins/`, `docs/runbooks/`), gitops (`platform/observability/`)
Story: As the platform owner, I hear about a stopped agent, a restarting platform pod or a broken rebuild without having to go and look.

Implementation Requirements:
- Jenkins: set the `lab-host` node to reconnect on its own after a drop (in Jenkins configuration as code), and alert when it has been offline for more than 15 minutes. Record in the runbook what to do when it sticks at "launching" (the 2026-12-10 lesson: a safe restart of the controller).
- An alert when any pod in `monitoring`, `argocd`, `kyverno` or the operator namespaces restarts more than twice in an hour (the Tempo lesson).
- Tempo: raise its memory headroom (peak 954 MiB of 1 GiB) or lower `GOMEMLIMIT`, and check a day under traffic.
- The rebuild drill again, through Jenkins, with no manual steps (SC-004 open check since 2026-11-20).
- Fix the flaky Notifications test `test_a_missing_queue_is_retried_not_fatal`.

Acceptance Criteria:
- Stopping the agent on purpose raises the alert; it reconnects on its own when allowed.
- Restarting a platform pod three times in an hour fires the alert; it clears.
- The rebuild drill passes with no manual step, timed, under 30 minutes.

Ticket 5.3 — Alerts That Find Problems (T087, T123)
Owner: Platform Engineer
Repos: gitops (`platform/observability/`), infra (`docs/slo.md`, `sprints/sprint-5/evidence.md`)
Story: As the platform owner, a real problem in checkout pages me through the SLO before anyone has to notice it on a dashboard.

Implementation Requirements:
- One RED dashboard per service (rate, errors, duration), generated as code beside `checkout.py`, each with deploy markers.
- Recording rules for the SLIs in `docs/slo.md`, and multi-window burn-rate alerts (fast and slow) as `PrometheusRule` resources.
- With traffic running, cause one fault in dev with its expected alert written down first; record how long the fast-burn alert takes to fire and to clear.
- T058's load bursts must not page: exclude the verify buyer, or time the burst outside the window, and record which.

Acceptance Criteria:
- Every service has a RED dashboard; the fault fires the fast-burn alert and it clears, both timed and recorded.

Ticket 5.4 — A New Service From the Template (T092, T093, SC-009)
Owner: Platform Engineer
Repos: app (the T027 template), gitops (`services/<name>`)
Story: As a developer, I get a new service running in dev, built, signed, policy-checked and on a dashboard, with one pull request to each repo and no platform change.

Implementation Requirements:
- T092: the template generates the service, its `gitops/services/<name>/{base,overlays}` with an `images` entry, and a RED dashboard.
- T093: generate `hello`, merge its PRs, time template-to-healthy in dev against SC-009 (under 30 minutes), record it in `sprints/sprint-5/evidence.md`, then remove it by PR.

Acceptance Criteria:
- `hello` is healthy in dev in under 30 minutes, signed and admitted under Deny, with no change outside its own folders.

Ticket 5.5 — Success Criteria, Measured (T094–T097, T101, verify_sprint5.sh)
Owner: Platform Engineer
Repos: infra (`sprints/sprint-5/`, `docs/adr/`), app (`Makefile`)
Story: As a reviewer, every success criterion in the spec has a measured result, and the platform's main decisions have their reasons written down.

Implementation Requirements:
- T094 SC-001: a timed onboarding (under 5 minutes) and listing with photos (under 2 minutes).
- T095 SC-002 at baseline: 15 minutes at the generator's baseline rate, p95 checkout under 2 s, excluding time on the payment page.
- T096 SC-007: Notifications stopped for 30 minutes; every sale completes; every queued email delivered within 5 minutes of recovery.
- T097 SC-010: every test manifest that breaks a policy is refused in CI and at admission, the signature policy included.
- T101: ADR 0006 (policy in CI and at admission) and 0007 (single-node Kind, and SSH-only access until Tailscale).
- `verify_sprint5.sh`: runs `verify_sprint4.sh`, then 5.1–5.4's checks (signed images everywhere, Deny refuses, prod-gate's base check, the alert rules loaded, the dashboards provisioned).

Acceptance Criteria:
- SC-001, SC-002, SC-007 and SC-010 each have a result row in the verification log; ADRs 0006 and 0007 are merged; `verify_sprint5.sh` passes from the workstation and in Jenkins.

4. Risks

| Risk | Mitigation |
| --- | --- |
| Deny blocks a pod the lab needs (a platform chart, a mirrored image, a Sigstore outage) | Only `ghcr.io/rclaye/*` is checked; a day of Audit with no findings first; tested in a throwaway namespace; the policy's failure behaviour decided and written down before the switch |
| Promoting Orders and Notifications turns on buying in prod | A separate decision with Richard; prod's webhook settings and Stripe sandbox checked first; they can stay at 0 replicas |
| Memory past the trigger after the prod promotions | Checkpoint 4 straight after; keep prod's extra services at 0 if needed |
| The prod-gate change locks out bot promotions or lets something through | Tested with a base-only PR and a normal promotion before merging; the old rule stays as a fallback |
| Holidays shrink the sprint | Pace checks on Dec 18, 23 and 30, said out loud either way; 5.6 is the first to go |
| Burn-rate alerts page on test bursts | Write the expected alert first; exclude the verify buyer or the burst window |
