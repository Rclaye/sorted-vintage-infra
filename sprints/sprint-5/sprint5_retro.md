# Sprint 5 Retrospective: Finish Project 1

> **Closed 2026-12-19,** 16 days before the planned Jan 4. Every timed or tested success criterion in the spec now passes (SC-006, a standing property, has no single result row), and the sprint objective is met except one check: the Jenkins agent being offline raises no alert. What was not done is listed under Carried Forward.

Sprint 5 started early, on 2026-12-12, to turn Sprint 4's half-finished work into a platform that enforces, alerts and has every success criterion measured. Ticket 5.1 (signed all the way to prod, Deny on) was done by Dec 13, five days before the first pace check expected it. Tickets 5.3, 5.4 and 5.5 followed by Dec 14. The last piece, a rebuild drill with no hand steps, took four tries between Dec 15 and Dec 19, and each failed try found a real gap.

Pace checks: **Dec 18, ahead** (everything but the drill done). Dec 23 and Dec 30 were not reached: the sprint closed first.

## What Was Built

| Ticket | What | Where |
| --- | --- | --- |
| 5.1 | Prod's BFF, Listings and Payments promoted from signed builds through prod-gate (BFF swap under load: 2,277 requests, 0 failed); prod-gate asks whenever any prod overlay renders differently, `base/` included; the signature check in **Deny**, failing closed; the app repo's `main` requires the build, tests and scans | gitops #115–#118, #137; app #43; infra #87, #90 (ADR-0006) |
| 5.2 | An alert on platform pods restarting; the Docker Desktop clock alert turned off; Tempo at 1280Mi, a day under traffic with 0 restarts; the flaky Notifications test fixed; the Jenkins agent relaunching itself (62 s); the Lab live pane as the alert view; **the clean rebuild drill, SC-004 in 6 min 55 s with no hand steps** | gitops #119–#121, #154, #157, #158; app #40; infra #88, #97, #99–#102 |
| 5.3 | 24 SLO recording rules and 8 multi-window burn-rate alerts; a timed fault (fast alert 24 min after the bad deploy, cleared 4 min after the fix); RED dashboards per service with deploy markers | gitops #123–#127 |
| 5.4 | `templates/service-gitops`; **SC-009: `hello` healthy in dev 6 min 54 s** from the template, then removed | app #41, #44–#46; gitops #147–#149; infra #93, #94 |
| 5.5 | **SC-001** listing 50 s, onboarding 4 min 8 s; **SC-002** 100% of checkouts under 1 s at baseline; **SC-007** Notifications down 30 min, every email within 2 s of recovery; **SC-010** 7 of 7 bad manifests refused at admission and in CI; ADR-0007; `verify_sprint5.sh` | infra #89, #91, #92, #95, #96, #98; gitops #146 (throwaway) |

Fixes found on the way: the BFF looped a seller back to Stripe while Stripe was verifying them (app #42), Payments trusted a stale "not ready" payout status (app #48), sellers landed on `/sell` instead of the item they were publishing after onboarding (app #49), and Notifications retried every 2 s instead of backing off, because RabbitMQ 4.3.4 doesn't count requeues (app #47).

## The Rebuild Drill, Four Tries

| Try | What happened | What it found | Fix |
| --- | --- | --- | --- |
| Dec 15, drill | Preflight and the destroy passed; the restore-PR pause timed out after an hour with nobody at the keyboard, leaving the lab destroyed | A drill can't be left alone at its pause | Runbook: approve prod-gate first, stay through the pause |
| Dec 15–16, recovery build | A normal build couldn't plan an empty host; after the fix, sv-dev replayed 15 hours of WAL, the `platform` sync timed out before Keycloak's wave, and three Argo CD syncs were needed by hand | A normal build couldn't rebuild from empty; restore time depends on the backup's age; the `platform` app had no sync retry | infra #99, #100; gitops #154 |
| Dec 18, build 86 | No hand steps, every app healthy in 5 min, but one order and one listing missing | The drill counted data before it was archived (`archive_timeout` 1 minute, the traffic generator writing all the time) | infra #101 |
| Dec 19, build 88 | **6 min 55 s, no hand steps, every count back exactly** | | |

Last month's T098 took 24 min 2 s with two hand steps. The difference is the fresh base backups: every database now restores in minutes, not the 22 minutes it took to get every app healthy in November.

## Verification

- **`verify_sprint5.sh` passes from the workstation** (2026-12-13, 125 PASS, 0 FAIL) **and in Jenkins**: the verify build after the Dec 15 rebuild passed every sprint's checks, and drill build 88 ended SUCCESS, verify included (both read by Richard).
- **Every timed or tested success criterion passes:** SC-001, SC-002, SC-004, SC-007, SC-009 and SC-010 this sprint; SC-003, SC-005 and SC-008 earlier. SC-006 (no change reaches prod outside an approved pull request) is a standing property: drift detection was shown in Sprint 1 (`sprints/sprint-1/spikes.md`) and prod-gate now covers every prod change, but it has no single result row in the verification log.
- **Open check 4.1** (a drill with no hand steps) closed; **no open checks** carried from earlier sprints.
- **122 of 126 tasks** ticked: T076 to T079 at this close, proven by the drill. Left: T090, T099, T102 (5.6) and T124 (backlog).
- Details and evidence per check are in [docs/verification-log.md](../../docs/verification-log.md#sprint-5), [evidence.md](evidence.md) and the [rebuild runbook's drill results](../../docs/runbooks/rebuild.md#drill-results).

## What Went Well

- **Started early, finished early.** Five of six tickets were done by Dec 14, a week into a three-week sprint. Ordering 5.1 first worked: signed prod builds unblocked Deny and gave the BFF's shutdown wait its real prod measurement.
- **Each failed drill found a real gap, and each fix was one small PR.** None was a workaround. The empty-host rebuild, the stale backup, the missing sync retry and the unarchived last minute are all things a real outage would have hit.
- **Data checks that count, not just health checks.** Build 86 had every app healthy and looked like a pass. Only the drill's before/after counts showed one missing order.
- **Measured before and after, again.** Notifications' backoff went from 2, 2, 2, 2 s to 2.0, 4.1, 8.1, 16.1 s on the live cluster; the drill went from 24 min 2 s to 6 min 55 s.
- **Clean measurements only.** The first SC-001 onboarding run (16 min 29 s, slowed by Claude helping in the browser pane) was recorded as invalid and rerun by Richard alone: 4 min 8 s.
- **Deny failing closed held up.** No pod was wrongly refused through two rebuilds and every deploy since Dec 13.

## What Did Not

- **A drill paused for an hour with nobody watching** destroyed the lab for a day. The pause times out, and nothing warns that it is waiting.
- **"Merged" didn't always mean merged.** Three times (#154, #100, #158) a squash-and-merge click didn't go through and was only caught by checking the PR's state. Check for the Merged badge.
- **Monitoring history does not survive a rebuild.** Prometheus, Loki, Tempo and Grafana live on volumes inside the Kind node; after each rebuild their history starts again. The 24-hour and 7-day verify checks still pass on the hour after a rebuild, so a pass there doesn't prove history was kept. Claude first said history had survived, then checked and corrected it.
- **The Jenkins agent being offline still raises no alert.** It relaunches itself and the Lab live pane shows it down, but nothing fires after 15 minutes offline (the one 5.2 check left **Open**).
- **A new service's SonarQube Cloud project is created unbound** to its repo, so its check is plain "SonarCloud Code Analysis" until it is bound by hand.
- **SC-009 says one pull request; the template takes two** (one per repo), and the gitops PR must merge before the app PR's deploy job.
- **Tempo's day under 1280Mi peaked at 84%** in short bursts: no restart, but thin.

## Carried Forward

- **An alert when the Jenkins agent is offline for more than 15 minutes** (5.2, Open).
- **5.6, not started:** synthetic sellers (T090), explainer round 3, the Jenkins comparison (T099) and its article (T102). Backlog: log intelligence (T124).
- **Keep monitoring history across rebuilds,** or say plainly that it starts again (a Project 2 decision: volumes under `~/sv-data`, or remote storage).
- **Promote prod Orders and Notifications from signed builds** before they run there (both are unsigned at 0 replicas; Deny would refuse them).
- **A Payments downgrade dry run** (rolling Payments back needs its database step first).
- **Bind new SonarQube Cloud projects** as part of the template, or document the hand step; reword SC-009 for two PRs.
- **The Sell page's CSP refusal of an inline style** (likely htmx's indicator; harmless).
- **Renew the SonarCloud token before about 2027-02-01.**
- **The next drill** goes `-r5` to `-r6`.
