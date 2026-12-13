# Verification log

Every acceptance check from the sprint tickets, with how it was checked, the result and where the evidence is. Automated checks also run in `sprints/sprint-N/verify_sprintN.sh`, which Jenkins runs at the end of every `infra-terraform` build; this log is mainly for the checks a script cannot do on its own: timings, approvals, drills, and anything done by hand.

**How to add an entry:** when a ticket closes, add one row per acceptance check. Say what was run, what came back, the date, and a link (PR, build number, `spikes.md` section or retro). If a check was skipped or only partly done, mark it **Open** and list it under [Open checks](#open-checks) instead of leaving it out.

Status: **Pass**, **Open** (not done or not recorded), **Partial** (done, but not the way the ticket asks).

## Open checks

| Ticket | Check | Why open | When |
| --- | --- | --- | --- |
| (none) | Every Sprint 2 check has run; Sprint 2 closed on 2026-11-12 (Tickets 2.7 and 2.8 below) | | |
| 4.1 | A rebuild drill through Jenkins with no hand steps (SC-004) | T098 passed on time but needed two hand steps; their fixes (infra #64, #65, gitops #79) have not been through a rebuild yet | Sprint 5 (carried at Sprint 4 close, 2026-12-11) |
| 4.5 | Unsigned app images are refused at admission (T122, Deny) | `verify-image-signatures` runs in Audit since 2026-12-08 (gitops #111). Every app image in sv-dev and sv-prod is signed since 2026-12-12 (Ticket 5.1); Deny waits for a day with no `image verification failed` in Kyverno's log, and for the decision on what happens when Sigstore or the registry cannot be reached | Sprint 5, from 2026-12-13 |
| 3.6 | A message failing five times lands in `notifications.orders.dead` on the live cluster | Proven on a throwaway RabbitMQ in Ticket 3.6; forcing it live means publishing a broken message by hand. `notifications.orders.dead` also holds 7 older messages of unknown origin (seen 2026-12-13) | Sprint 5, a separate run |
| 5.2 | Tempo through a day under traffic with 1280Mi | Restarted with the new limit at 2026-12-12 08:34 UTC | 2026-12-13 after 08:34 UTC |
| 5.2 | Stopping the Jenkins agent on purpose raises an alert, and it reconnects on its own | `retentionStrategy: always` is set but not tried on purpose; no alert after 15 minutes offline, only the Lab live pane's state | Sprint 5 |
| 5.4 | CI creates a new service's SonarQube Cloud project | The step found all seven existing projects; creating one first happens with `hello` | Sprint 5, T093 |

The three checks that were never run in Sprints 0 and 1 (two from 0.2, one from 1.4) were run on 2026-11-05; see their rows below.

## Sprint 0

| Ticket | Check | How | Result | Date | Evidence |
| --- | --- | --- | --- | --- | --- |
| 0.1 | The old SonarQube token is revoked and the old RDS password no longer works | The AWS account that held RDS, EC2 and the SonarQube host no longer exists; the class SonarQube server is believed gone | Pass, by removal | 2026-10-28 | Sprint 0 retro |
| 0.1 | `audit-old-secrets.sh` reports zero findings, or each is listed with its fix | gitleaks over 12 public repos found nothing; the file-history check found Terraform state and tfvars in two repos, which were made private | Pass | 2026-10-28 | Sprint 0 retro |
| 0.2 | A commit with a test AWS key is blocked locally | Test commit with a fake key | Pass: gitleaks rule `aws-access-token` blocked it | 2026-10-28 | Sprint 0 retro |
| 0.2 | ...and, if forced, fails the `checks` workflow | Randomly generated fake AWS-style key ID committed with `--no-verify` on a throwaway branch and PR | Pass: `secret-scan` failed, gitleaks rule `aws-access-token`; GitHub push protection did not block a key ID alone, so gitleaks is the layer that caught it. PR closed unmerged, branch deleted | 2026-11-05 | infra #28 (closed) |
| 0.2 | A direct push to `main` is rejected | Empty commit pushed to `main` from a throwaway clone, after confirming the ruleset has no bypass actors | Pass: "push declined due to repository rule violations: changes must be made through a pull request"; `main` unchanged | 2026-11-05 | ruleset `protect-main` |
| 0.2 | All three repos show a green `checks` run on their first PR | First PR in each repo | Pass: `pre-commit` and `secret-scan` green | 2026-10-28 | Sprint 0 retro |
| 0.3 | `kind version`, `terraform version`, `docker info` succeed on the lab host | Ran on the lab host | Pass; disk freed from 7.8 GB to 73 GB first | 2026-10-28 | Sprint 0 retro |
| 0.4 | `ssh lab-admin hostname` succeeds with key login | From the workstation | Pass | 2026-10-28 | Sprint 0 retro |
| 0.5 | Both ADRs merged by PR with green checks; spec, plan and tasks committed | ADRs in `docs/adr/`; Spec Kit workspace merged | Pass | 2026-10-30 | Sprint 0 retro; infra #2 |

## Sprint 1

### Ticket 1.1: confirm the research decisions

| Check | How | Result | Date | Evidence |
| --- | --- | --- | --- | --- |
| Kind survives `docker stop` / `docker start` with its data | Throwaway cluster with a PVC-backed pod | Pass: API back in 4 s, data intact | 2026-11-01 | `spikes.md` T008 |
| Stripe: one signing secret per sandbox covers platform and connected-account events | Two `stripe listen` sessions and a receiver that only logs whether signatures verify | Pass, with the move to Accounts v2 (R17) | 2026-11-01 | `spikes.md` T009 |
| Three merged PRs with the new hooks and green checks | | Pass | 2026-11-02 | infra #6, app #1, gitops #1 |

### Ticket 1.2: cluster and Argo CD from one Terraform apply

| Check | How | Result | Date | Evidence |
| --- | --- | --- | --- | --- |
| `terraform apply` for `cluster` then `bootstrap` succeeds, and a second plan shows no changes | Applied on the lab host as `bot`; plans re-run by the verify script | Pass | 2026-11-02, rechecked 2026-11-05 | infra #7; `verify_sprint1.sh` |
| Port 443 bound to `127.0.0.1` only | `docker port sorted-vintage-control-plane 443` | Pass (80 too) | 2026-11-05 | `verify_sprint1.sh` |
| No `*.tfvars` tracked other than the example | `git ls-files` | Pass | 2026-11-05 | `verify_sprint1.sh` |

### Ticket 1.3: platform add-ons by Argo CD

| Check | How | Result | Date | Evidence |
| --- | --- | --- | --- | --- |
| Every Argo CD Application Synced and Healthy | `kubectl get applications -n argocd` | Pass: 28 of 28 | 2026-11-05 | `verify_sprint1.sh`, Jenkins builds #4–#6 |
| Each Postgres cluster archives WAL, and a base backup exists in Garage | `ContinuousArchiving` condition; `kubectl get backups.postgresql.cnpg.io -A` | Pass: archiving True in `sv-dev` and `sv-prod`; 9 completed scheduled backups across `sv-dev`, `sv-prod` and `keycloak` | 2026-11-05 | `verify_sprint1.sh`; Sprint 1 retro, Ticket 1.6 |
| Backup restores (spike) | Base backup, WAL archive and `bootstrap.recovery` into a new cluster on `sv-spike` | Pass: all rows, databases and roles back | 2026-11-02 | `spikes.md` T022 |
| A platform Deployment deleted by hand is put back by Argo CD (once) | `kubectl -n traefik delete deployment traefik` | Pass: recreated in 0.6 s, HTTPS back in 1.4 s | 2026-11-03 | `spikes.md`, drift check; infra #15 |
| Observability round trip (spike) | One trace, log and metric over OTLP, read back from Tempo, Loki and Prometheus | Pass | 2026-11-03 | `spikes.md` T019, T020 |
| Keycloak realms import once and are never overwritten (spike) | Restart after first import; client-credentials tokens; wrong secret | Pass | 2026-11-03 | `spikes.md` T025, T109 |

### Ticket 1.4: policy at admission and in CI

| Check | How | Result | Date | Evidence |
| --- | --- | --- | --- | --- |
| `kubectl apply --dry-run=server` rejects every `tests/policy/bad/` file and accepts `good/` | Server-side dry runs against the lab | Pass: 6 rejected, 3 accepted | 2026-11-03, rechecked 2026-11-05 | `spikes.md` T026; `verify_sprint1.sh` |
| A PR adding a bad manifest under a service overlay fails its policy check | Throwaway gitops PR pointing the dev BFF overlay at `docker.io/library/nginx:1.29` | Pass: the `policy` job failed with "Images must come from ghcr.io/rclaye/; not allowed: docker.io/library/nginx:1.29"; PR closed unmerged, branch deleted | 2026-11-05 | gitops #21 (closed) |

### Ticket 1.5: service template and the delivery path

| Check | How | Result | Date | Evidence |
| --- | --- | --- | --- | --- |
| A merged BFF change runs in `sv-dev` with no manual step | App merge, build, GHCR, `sv-deployer` opens the gitops PR, auto-merge, Argo CD sync | Pass: `/healthz` 200, 401 without a token | 2026-11-05 | app #3, gitops #16 |
| The promotion PR cannot merge without the `prod` approval; prod then runs the same tag | Promote workflow, approval in the `prod` environment | Pass: `bff-prod` 2/2 on the dev tag | 2026-11-05 | gitops #17 |
| `git revert` of the promotion returns prod to its previous state | Revert PR through the same gate | Pass; re-promoted afterwards | 2026-11-05 | gitops #18, #19; infra #18 |

### Ticket 1.6: working sessions

| Check | How | Result | Date | Evidence |
| --- | --- | --- | --- | --- |
| `make down` then `make up` returns every app to Healthy in under 10 minutes | Timed over SSH as `bot` | Pass: down 3 min 59 s, up 75 s to 28 apps healthy | 2026-11-05 | Sprint 1 retro |
| Grafana history from before the stop is still there | Prometheus `count(up)` range query across the stop | Pass: samples back to 22:45 UTC readable after `make up` | 2026-11-05 | Sprint 1 retro |
| `make down` changes nothing: only scheduled backups, no app out of sync | Backup list before and after; Argo CD status | Pass: the same 9 backups; 28 Synced | 2026-11-05 | Sprint 1 retro |

### Ticket 1.7: Jenkins and SonarQube Cloud

| Check | How | Result | Date | Evidence |
| --- | --- | --- | --- | --- |
| Jenkins listens on `127.0.0.1:8080` only, as the workstation's Jenkins account, and answers | `netstat` and `ps` (no sudo) from the workstation | Pass | 2026-11-05 | `verify_sprint1.sh` (workstation mode) |
| The everyday account cannot read the agent key; the workstation's Jenkins account is not an admin | File read test; `dsmemberutil` | Pass | 2026-11-05 | `verify_sprint1.sh` (workstation mode) |
| Exactly one job, `infra-terraform`, building `main` only | Defined in `jenkins/casc.yaml`; UI shows the one job | Pass | 2026-11-05 | `casc.yaml`; Jenkins UI |
| The `lab-host` agent runs as `bot` (not an admin) and a run shows plan, a paused approval and apply | A `terraform_data` record gave the pipeline a harmless change | Pass: `1 to add`, paused, approved by Richard, applied, `verify` green | 2026-11-05 | infra #25; build #6 |
| A PR to `sorted-vintage-app` shows the SonarQube Cloud quality gate | PR check and bot comment; SonarQube Cloud API | Pass: "Quality Gate passed" | 2026-11-05 | app #4; `verify_sprint1.sh` |
| Every Jenkins build checks the live lab (T107) | `verify` stage running the sprint's script with `MINI=local` | Pass | 2026-11-05 | infra #23; builds #4–#6 |

### Ticket 1.8: verify and measure

| Check | How | Result | Date | Evidence |
| --- | --- | --- | --- | --- |
| `verify_sprint1.sh` passes | From the workstation, and on the lab host as the Jenkins `verify` stage | Pass | 2026-11-05 | infra #23; builds #4–#6 |
| The retro records measured memory by component next to the plan | Prometheus working sets now and over 24 h | Pass: 6.16 GiB of pods against the plan's 9.5 GB | 2026-11-05 | Sprint 1 retro |

## Sprint 2

### Ticket 2.1: retire the sprint's risks first

| Check | How | Result | Date | Evidence |
| --- | --- | --- | --- | --- |
| `spikes.md` records the redirect result, the JVM memory and flags, the token decision, browser-free onboarding, the keycloak-config-cli result and the Keycloak check | Each spike run and written up | Pass, except the registration email to Mailpit (Open, above) | 2026-11-05 | infra #31, `sprints/sprint-2/spikes.md` |
| No change to the lab cluster beyond reads; spikes run on `sv-spike`, deleted afterwards | Spikes on `sv-spike` only; live Keycloak read with kcadm; `kind get clusters` afterwards | Pass: only `sorted-vintage` left | 2026-11-06 | `spikes.md` |

### Ticket 2.2: Java in CI, the BFF Ingress and Keycloak from Git

| Check | How | Result | Date | Evidence |
| --- | --- | --- | --- | --- |
| A PR adding a Gradle service shows build, Trivy and the SonarQube Cloud quality gate; after merge its dev tag reaches gitops with no manual step | The Listings PRs, the first Gradle service | Pass: build, image start check, Trivy and quality gate green on app #7; the dev tag PRs (gitops #28, #29) opened and auto-merged | 2026-11-07 | app #5, #6, #7; gitops #28, #29 |
| `https://dev.sortedvtg.lan:8443/healthz` answers 200 from the workstation's browser through the tunnel | Richard in the workstation's browser; also curl through the tunnel with the mkcert CA, dev and prod | Pass: `{"status":"ok"}`; certificate `*.sortedvtg.lan` verified | 2026-11-06 | gitops #22 |
| `infra-terraform` stays green with `sprints/sprint-2/` present and no `verify_sprint2.sh` | Jenkins builds after the Sprint 2 folder landed | Pass: `verify` chose `verify_sprint1.sh` and passed | 2026-11-07 | Jenkins builds on `f884254` and `5e65fc0` |
| A client setting changed in a realm file reaches the live `sv-dev` realm after one sync, with no admin-console edit | Added the `seed` client to `sv-dev.json`; Argo CD synced `keycloak`, the PostSync Job ran; checked with kcadm | Pass: `seed` present with only `view-users` and `manage-users`, secret equal to the Terraform value, `sv-prod` and other clients unchanged; Job took 28 s | 2026-11-07 | gitops #24 (Job: #22; secrets: infra #33); spike runs 2 and 3 in `spikes.md` |

### Ticket 2.3: Listings service and its data

| Check | How | Result | Date | Evidence |
| --- | --- | --- | --- | --- |
| `listings-dev` and `listings-prod` are Synced and Healthy; `/healthz` answers in both namespaces; Flyway reports V1 applied | Argo CD status; `/healthz` through the API server proxy; `flyway_schema_history` in each `listings` database | Pass: 1 pod each, 0 restarts; `{"status":"UP"}`; `1 listings true` in dev and prod | 2026-11-07 | gitops #26, #29, #31, #32 |
| Its metrics appear in Prometheus and a request's trace in Tempo | Prometheus `up` and `jvm_memory_used_bytes` for the `listings` Service; Tempo search `service.name=listings` | Pass (dev): target up, JVM metrics present; traces found | 2026-11-07 | gitops #33 (Tempo fixed first) |

### Ticket 2.4: Listings features: drafts, photos, search, seller profile

| Check | How | Result | Date | Evidence |
| --- | --- | --- | --- | --- |
| T033 passes in CI, with the SonarQube Cloud gate green | App CI `build listings` (`./gradlew build`: contract tests on Testcontainers Postgres and Garage); SonarQube Cloud on the pull request | Pass: 48 tests pass, 5 publish tests skipped until T046; quality gate passed with 0 new issues, 0 hotspots and 0 dependency risks | 2026-11-10 | app #9 |
| A `.txt` renamed to `.jpg` gets 415 `photo_type_rejected` and an 11 MB image 413 `photo_too_large`; neither leaves an object in Garage | `ListingsContractTest` (`textRenamedToJpgIs415AndLeavesNothingBehind`, `elevenMegabytesIs413AndLeavesNothingBehind`), which list the bucket and count photo rows after each upload; run on the lab host and in CI | Pass: 415 and 413 with the contract's body; no object under the listing's prefix and no photo row | 2026-11-10 | app #9 |
| The new Listings runs in `sv-dev` and its public routes answer as the contract says | Argo CD status after the dev-tag PR; requests through a port-forward to the `listings` Service | Pass: Synced and Healthy, 0 restarts, no warning or error logs; `GET /listings` 200 `{"items":[],"next_cursor":null}`; `limit=61` and an unknown category 422; an unknown listing or seller 404; `POST /listings` without a token 401 | 2026-11-10 | app #9, gitops #34 |
| Create a listing and upload a photo in `sv-dev` | By hand in the workstation's browser through the BFF (Ticket 2.6 walkthrough) | Pass: draft "Stussy Shirt" created 01:57:58 UTC, photo stored in Garage 01:59:26 | 2026-11-11 | app #12, #14 |

### Ticket 2.5: Payments: onboarding and Connect events

| Check | How | Result | Date | Evidence |
| --- | --- | --- | --- | --- |
| T034 passes in CI, with the SonarQube Cloud gate green | App CI `build payments` (pytest with Testcontainers Postgres on Python 3.12); SonarQube Cloud project `rclaye_sv-payments` | Pass: 59 tests in #10, 62 in #11 (3 template `azp` tests skipped by design); gate passed with 0 new issues on its first scan | 2026-11-10 | app #10, #11 |
| A request with a bad `Stripe-Signature` gets 400 and stores nothing; a replayed event is a no-op | Requests to Payments in `sv-dev` through a port-forward on the lab host, signed there with the `stripe` Secret's value (never printed); inbox rows counted in the `payments` database | Pass: no signature and a wrong secret each 400 `invalid_signature`, 0 rows; a signed test event 200, its replay 200 `duplicate`, 1 row (`evt_verify_1794350442`, type `v1.verify.ping`) | 2026-11-10 | gitops #35, #36 |
| After test onboarding, payout status turns `ready` through the forwarder | Test seller 1 created with Payments' code in the dev sandbox; Stripe-hosted onboarding completed in the workstation's browser; forwarder logs and the `payment_event` inbox read on the lab host | Pass with a finding: 19 thin events forwarded, each 200, verified, stored once and applied; Stripe's account read still showed `restricted` after the last event, so `ready` came from the next reconciliation about 3.5 minutes later. Fixed in app #11 (a second read 10 seconds after an account event); two request bugs found here fixed in #11 too | 2026-11-10 | app #11, gitops #35 |
| With the forwarder stopped, payout status turns `ready` within 5 minutes through reconciliation | Dev forwarder at 0 replicas by gitops #38; test seller 2 created with app #11's code and onboarded in the browser; `connected_account` polled | Pass: 0 events received for the account; `ready` at 00:01:15 UTC, about 3.5 minutes after submitting; forwarder restarted by gitops #39 | 2026-11-11 | gitops #38, #39 |
| `POST /connected-accounts/me/onboarding-link` live in `sv-dev` | By hand through the BFF's "Set up payouts with Stripe" (Ticket 2.6 walkthrough) | Pass: Payments created the seller's account at 01:53:04 UTC and returned a hosted link the browser followed | 2026-11-11 | app #11, #14 |

### Ticket 2.6: Publish, sign-in and the pages

| Check | How | Result | Date | Evidence |
| --- | --- | --- | --- | --- |
| T046, T047 and T048 pass in CI, with the SonarQube Cloud gate green | App CI on each PR; SonarQube Cloud `rclaye_sv-listings` and `rclaye_sv-bff` | Pass: Listings 59 then 60 tests, BFF 62 tests; the BFF gate first failed on `pythonsecurity:S7044` (API traversal in the photo route), fixed by accepting only listing and photo UUIDs, then passed | 2026-11-11 | app #12, #13, #14 |
| Quickstart step 2 by hand in dev, with times (SC-001): onboarding under 5 minutes, publishing after onboarding under 2 minutes, the listing in browse within 5 seconds | Richard in the workstation's browser on `https://dev.sortedvtg.lan:8443`, with a stopwatch; server times from Keycloak, Payments, Listings and Mailpit | Pass: sign-up with the verification email in Mailpit (01:51:40 UTC), signed in 01:52:31; onboarding about 4 minutes by stopwatch (account created 01:53:04, `ready` 01:56:55, 4 seconds after Stripe's last events thanks to the second read from app #11); listing under 2 minutes by stopwatch (draft 01:57:58, published 01:59:33); in browse at once (published and available in one transaction) | 2026-11-11 | app #11, #12, #14; gitops #45, #46 |
| A registration email from the live `sv-dev` realm reaches Mailpit (open since Ticket 2.1) | The walkthrough's sign-up; Mailpit's API read on the lab host | Pass: "Verify email" received 01:51:40 UTC; the link signed the user in | 2026-11-11 | gitops #45 |
| Sign-in is safe against the usual mistakes | BFF tests: forged `state`, a token for another client, a replayed nonce, a tampered cookie, refresh and a refused refresh, CSRF on forms and logout, off-site `next`, HTML escaping, photo paths | Pass: all covered in `tests/test_signin.py` and `tests/test_pages.py`; Content-Security-Policy `'self'` only (form-action also Stripe), `X-Frame-Options: DENY`, checked live from the workstation | 2026-11-11 | app #14 |
| The timed check that a published listing is in browse within 5 seconds, automated (T113) | `verify_sprint2.sh` (Ticket 2.8 below) | Pass: automated in Ticket 2.8 | 2026-11-12 | infra #47 |

### Ticket 2.7: seed data

| Check | How | Result | Date | Evidence |
| --- | --- | --- | --- | --- |
| A pod can sign in through the BFF login form (spike) | Throwaway pod in `sv-dev`: names sent to Traefik's Service, a temporary user made with the `seed` client and deleted after | Pass: `/login` 303, Keycloak form 200, credentials 302, callback 303 to `/sell`, `/sell` 200 signed in; user deleted 204. TLS then trusted what Traefik served; the job pins the Terraform certificate instead | 2026-11-12 | [spikes.md](../sprints/sprint-2/spikes.md#in-cluster-sign-in-t051-t115), infra #45, #46 |
| Only the `seed` client may link a seller to a Stripe account, and only in dev | Payments tests; live: a `seed` token on `PUT /connected-accounts/{sub}` in dev | Pass: 15 new tests (404 unless `ACCOUNT_LINK_AZP` is set, 403 for other clients); live token carries `aud: payments`, the route answered 422 to an empty body (past 404 and 403) | 2026-11-12 | app #15, gitops #48 |
| After a sync, browse in dev shows 50 seeded listings | `seed-dev` synced; Job log; Listings search read from a pod | Pass: Job succeeded on its first try, demo sellers linked with payouts `ready`, verify seller created unlinked; search held 51 listings, the 50 seeded (`#01`–`#50`, 25 per demo seller) each with a photo, plus the walkthrough's | 2026-11-12 | app #16, gitops #52, infra #44, #46 |
| Running the hook again changes nothing | Seed tests: a second run only fills gaps; a seller already present is updated, not created | Pass in tests (13 tests, 87% coverage); a second run in the lab not yet seen | 2026-11-12 | app #16 |
| The verify seller is onboarded once by hand and its id kept out of Git | Richard on `/sell/onboarding` with Stripe's test values; id read from Payments' database and added to `seed_sellers` on the lab host | Pass: payouts `ready`, account `active`/`active`; Jenkins apply put it in Secret `seed-sellers` | 2026-11-12 | this log; `secrets.auto.tfvars` on the lab host |

### Ticket 2.8: verify and measure

| Check | How | Result | Date | Evidence |
| --- | --- | --- | --- | --- |
| `verify_sprint2.sh` passes from the workstation, after `verify_sprint1.sh` | Run from the workstation, twice | Pass: 72 checks, Sprint 1 and Sprint 2; one skip (`/webhooks/stripe` is Sprint 3) | 2026-11-12 | infra #47 |
| Bad Stripe signatures refused | Unsigned POST to Payments `/webhooks/stripe-connect` through the API server, `sv-dev` and `sv-prod` | Pass: 400 in both | 2026-11-12 | infra #47 |
| A scripted listing by the verify seller is in search within 5 seconds, then deleted; bad photo type and size refused (T113) | `verify_selling.sh` on the lab host: sign-in through the BFF form, renamed `.txt`, 11 MB image, two photos, publish, search polled every 0.25 s, delete | Pass: 415 `photo_type_rejected`, 413 `photo_too_large`; in search 0.05 s after publishing; after delete 404 and gone from search | 2026-11-12 | infra #47, app #17 |
| The Jenkins `verify` stage runs Sprint 2's checks, read-only | `infra-terraform` build after infra #47 (apply of `seed-sellers`, then verify with `MINI=local`) | Pass as reported by Richard; the build page needs a sign-in, so it was not read from here | 2026-11-12 | Jenkins `infra-terraform` |
| Memory re-measured with the services running (T119) | Prometheus working sets through the API server proxy, as T032; `docker stats`; `memory_pressure` | Pass: pods 8.29 GiB (24 h median 7.96, p95 8.37, peak 8.81), node 9.28 of 11.91 GiB, lab host 55% free | 2026-11-12 | [sprint2_retro.md](../sprints/sprint-2/sprint2_retro.md#memory-measured-again-t119) |

## Sprint 3

### Ticket 3.4: Orders service (T061–T065, T070)

| Check | How | Result | Date | Evidence |
| --- | --- | --- | --- | --- |
| T054 passes | The 15 contract tests written first in Ticket 3.2, `xfail` removed, on Postgres 17 (testcontainers) on the lab host; then CI | Pass: all 15; 55 passed in the service, 3 skipped (template tests for `azp`-checking services); CI build, pre-commit, secret-scan and SonarCloud green | 2026-11-15 | app #20 |
| An order's state and its event are never seen apart | Tests: one outbox row per state change, none for `pending`, none when a result for a final order repeats; Listings down during a result answers 503 and writes neither; the relay leaves `published_at` empty when the broker gives no confirm | Pass in tests (state and outbox row commit in one transaction); live check open until Orders runs (Ticket 3.7) | 2026-11-15 | app #20 |
| The relay publishes with publisher confirms under the row's trace context (T065, R9) | Test against RabbitMQ 4.3.4 (the lab's version) in a container: relay one row, read it from a queue bound to `order.*` | Pass: routing key `order.paid`, message ID and `event_id` = the outbox row, persistent, `traceparent` in the checkout's trace; `published_at` set after the confirm | 2026-11-15 | app #20 |
| Expiry releases, cancels and waits; a late success is refunded (T064, R8) | Tests: an expired order with a PaymentIntent stays `pending` after release and cancel, then `canceled` → `failed`; a success after expiry finds the hold released → `refunded`; a second pass does nothing | Pass in tests | 2026-11-15 | app #20 |
| The topology is in both environments (T070) | gitops #58 synced; `kubectl get` the operator objects; `rabbitmqctl list_exchanges`, `list_queues`, `list_bindings` in `sv-dev` and `sv-prod` | Pass: `orders-dev` and `orders-prod` Synced/Healthy (37 apps); 7 objects Ready in each; `orders` topic, `orders.dlx` fanout, `notifications.orders` quorum with `x-delivery-limit` 5 and `x-dead-letter-exchange` `orders.dlx`, `notifications.orders.dead` quorum, bindings `order.paid`, `order.refunded` and the dead-letter one | 2026-11-15 | gitops #58 |

### Ticket 3.5: Payments charges, webhook, ledger and refunds (T066–T069)

| Check | How | Result | Date | Evidence |
| --- | --- | --- | --- | --- |
| T055 and the ledger properties pass | The 14 contract tests and 9 ledger property tests written first in Ticket 3.2, `xfail` removed, plus 10 new ones, on the lab host; then CI | Pass: 108 passed, 3 skipped (template tests for `azp`-checking services); build, pre-commit, secret-scan and SonarCloud green (85.7% coverage on new code) after one false-positive fix | 2026-11-16 | app #21 |
| Money follows what Orders answers (T067, T068, R8) | Tests: success and `paid` writes the sale pair once; success and `refunded`, or a success for a `failed` order, refunds with `reverse_transfer` and `refund_application_fee` and the order sums to zero; a decline cancels the PaymentIntent; Orders' 404 and 503 keep the event and retry | Pass in tests | 2026-11-16 | app #21 |
| Reconciliation stores a missed outcome once (T069, R5) | Test: a PaymentIntent open after 2 minutes is read from Stripe, stored as `recon:<id>:<status>`, applied by the worker, then no longer asked about | Pass in tests | 2026-11-16 | app #21 |
| Settings before the image | gitops #59 merged first (prod-gate approved); Payments restarted on its old images; then app #21 and its deploy PR | Pass: `payments-dev` and `payments-prod` Synced/Healthy on `0c94c6e`; then `sv-payments:19dd950` running 1/1 in sv-dev on `04d8283` | 2026-11-17 | gitops #59, #60 |
| The forwarder's platform session gets 200, not 404 (T067) | In sv-dev, a $5 sandbox PaymentIntent confirmed with `pm_card_chargeDeclined` through the Stripe CLI in the forwarder pod (`stripe trigger` cannot, spikes 3.1) | Pass: `payment_intent.payment_failed` → `[200] POST http://payments/webhooks/stripe`; Payments logged "payment event stored", and the worker applied it as `not_ours` 2 s later (not created through Payments) | 2026-11-17 | this row |
| A cancel reaches Payments at once | gitops #61 adds `payment_intent.canceled` to the platform session (before, cancels came only through reconciliation, 2–7 min); a sandbox PaymentIntent created and cancelled with the CLI in sv-dev | Pass: forwarder Synced/Healthy on `567e7f3` in both namespaces; `payment_intent.canceled` → `[200]`, stored and applied as `not_ours` in about 1 s | 2026-11-17 | gitops #61 |
| A live call through Payments' own `/payment-intents` | Needs Orders' token and a real order | **Open** (see [Open checks](#open-checks)) | | Ticket 3.7 |

### Ticket 3.6: Notifications (T071, T072)

| Check | How | Result | Date | Evidence |
| --- | --- | --- | --- | --- |
| T057 passes | The 9 contract tests written first in Ticket 3.2, `xfail` removed, on the lab host; then CI | Pass: all 9; 99 passed in the service, 3 skipped (template tests for `azp`-checking services); build, pre-commit, secret-scan and SonarCloud green | 2026-11-17 | app #22, #23, #24 |
| A redelivered event sends nothing | Tests: the same `order.paid` delivered three times sends two emails; on RabbitMQ 4.3.4, published twice, two emails; two copies handled at the same moment send once (per-event lock, app #23) | Pass in tests | 2026-11-17 | app #22, #23 |
| A message failing five times is dead-lettered and its row `dead_lettered` (FR-017) | Tests: requeue four times, reject on the fifth failure; on RabbitMQ 4.3.4 with the T070 topology (quorum, `x-delivery-limit` 5, `orders.dlx`), a send failing every time lands in `notifications.orders.dead` with `x-first-death-reason` `rejected`; a broken message goes straight there | Pass in tests; live check open until Notifications runs (Ticket 3.7) | 2026-11-17 | app #22 |
| The Notification table (T071) | Postgres 17 (testcontainers): `(event_id, template)` unique, attempts capped at 5 by a check, template and state checks, migration at startup under an advisory lock | Pass | 2026-11-17 | app #22 |
| The consumer shuts down and reconnects cleanly | The `main` build for #22, and a re-run for #23, hung in `test_rabbitmq.py` (cancelled at 12 and 19 minutes); faulthandler stacks showed aio-pika's robust-connection tasks holding the event loop open. Bounded waits (app #23), then a plain connection with the consumer's own reconnect (app #24); a test drops the connection and consuming resumes | Pass: #24's PR and `main` builds, 99 passed in 22 s on CI; 10 runs in a row on the lab host | 2026-11-17 | app #23, #24 |
| SonarCloud checks `main` for sv-notifications and sv-orders | Jenkins verify failed on app `f585c7f` (no SonarCloud check); both projects were private, main branch `master`, unbound; made public, renamed to `main`, bound to the repo (monorepo) | Pass: `[sv-notifications] SonarCloud Code Analysis` on app `1e45a68`; Jenkins verify green | 2026-11-17 | app #24, Jenkins |
| The `notifications` Keycloak client, view-users only | infra #55 (Jenkins apply: 2 added, 3 changed), then gitops #62 (config-cli imported both realms); from each environment's Payments pod, a client-credentials token as `notifications`, then a user read through the admin API | Pass: token 200 in both realms, `azp` `notifications`, roles `view-users`, `query-users`, `query-groups` only; sv-dev read a user's email (domain `sortedvtg.lan`) and a write was refused 403; sv-prod has no users to read yet | 2026-11-17 | infra #55, gitops #62 |

### Ticket 3.7: checkout in the BFF, the manifests, `order_id` everywhere (T073, T074, T083)

| Check | How | Result | Date | Evidence |
| --- | --- | --- | --- | --- |
| Orders and Notifications run in sv-dev, each with its own RabbitMQ user (T074) | gitops #63 synced; `kubectl get` the operator's `User` and `Permission` objects; key names and characters of the generated credentials; `rabbitmqctl list_queues` | Pass: 39 apps Synced/Healthy (`notifications-dev`, `notifications-prod` new); both users Ready in sv-dev and sv-prod, 32-character credentials that need no URL escaping; Orders and Notifications ready, 0 restarts, migrations at head; `notifications.orders` 1 consumer; prod at 0 replicas until promoted | 2026-11-18 | gitops #63 |
| Each service's RabbitMQ user may do only its job | A throwaway RabbitMQ 4.3.4 container on the lab host, the T070 topology, users with the manifests' permissions | Pass: Orders' passive exchange check and confirmed publish pass, reading `notifications.orders` is refused; Notifications' passive queue check, get and reject into `notifications.orders.dead` pass, publishing to `orders` is refused | 2026-11-17 | gitops #63 |
| The BFF checkout (T073) | 33 new tests (CSRF, Idempotency-Key reuse, refusals, the client secret never in logs, the pay page's own CSP, polling until final, plain-word outcomes); SonarCloud | Pass: 103 BFF tests; quality gate passes with browser assets left out of coverage (`checkout.js` is exercised by the walkthrough) | 2026-11-18 | app #25 |
| Quickstart step 3, a paid purchase (acceptance) | In the browser pane as `test-user`: Hermes Silk scarf #26 ($14, Demo Seller 2), Stripe test card 4242 | Pass: order page turned PAID by itself; Stripe's `payment_intent.succeeded` at 04:52:35.6, order `paid` and the ledger's sale pair ($1.40 platform, $12.60 seller) at 04:52:36.2, `order.paid` published 04:52:37.2, both emails sent 04:52:37.3 (buyer "Your order is confirmed", seller "You sold"); the listing `sold` | 2026-11-18 | app #25, gitops #63 |
| Quickstart step 3, a declined card (acceptance) | Hermes Silk scarf #16 ($34), Stripe test card 4000 0000 0000 0002 | Pass: the pay page said the card was declined and nothing was charged, Pay disabled; `payment_intent.payment_failed` at 04:54:28.2, the hold released and the order `failed` (`card_declined`) at 04:54:29.2, Payments cancelled the PaymentIntent (200), the `canceled` event came back through the forwarder and changed nothing; the listing `available` again; no email | 2026-11-18 | app #25, gitops #61, #63 |
| An order's state change and its event are seen together (open since 3.4) | The paid purchase above: `order closed` (`paid`) and `outbox published` in Orders' log, then Notifications consuming it | Pass | 2026-11-18 | app #20, #25 |
| A PaymentIntent through Payments' own API, its outcome applied to a real order (open since 3.5) | Both purchases above: Orders called `POST /payment-intents`; each outcome reached Orders' `payment-result` | Pass (create, success, decline); the cancel route through expiry stays open | 2026-11-18 | app #21, #25 |
| A live order's emails in Mailpit (open since 3.6) | The paid purchase above | Pass; the live dead-letter check stays open | 2026-11-18 | app #22, #25 |
| `order_id` on spans and log lines in every service (T083) | Tests in each service; then a $20 test purchase (Laura Ashley dress #14) in sv-dev; count each service's log lines with that `order_id`; Tempo search `{ span.order_id = "…" }` | Pass: BFF 8, Orders 10, Payments 8, Notifications 6 lines (access lines, outgoing calls, webhook work found by baggage); Listings wrote no log lines, and Tempo has its spans with `order_id` in all 3 traces; baggage that is not a UUID is ignored (tested) | 2026-11-18 | app #26 |

### Tickets 3.1 to 3.3: spikes, contract tests first, Listings reservations

| Check | How | Result | Date | Evidence |
| --- | --- | --- | --- | --- |
| The sprint's risks retired first (3.1) | Spikes on `sv-spike` and the dev Stripe sandbox: destination charge and full refund, why `stripe trigger` fails, the Payment Element under the BFF's CSP, the T070 topology, the Notifications Keycloak client | Pass, each with the changes it named, all used later in the sprint | 2026-11-12 | [spikes.md](../sprints/sprint-3/spikes.md), infra #51 |
| Contract tests written first (3.2) | 53 tests as strict xfails (pytest) or `@Pending` (JUnit), each naming its task, so CI fails if one passes with its marker on | Pass: CI green with every marker; each later ticket removed its markers (Listings 8, Orders 15, Payments 21, Notifications 9) | 2026-11-13 | app #18, infra #52 |
| Listings holds an item for one buyer only (3.3, T059, T060) | The 8 reservation tests without `@Pending`; Flyway at version 2 and the sweeper running in sv-dev | Pass | 2026-11-13 | app #19 |

### Ticket 3.8: verify and measure (T075, T058, T113, memory checkpoint 1)

| Check | How | Result | Date | Evidence |
| --- | --- | --- | --- | --- |
| `verify_sprint3.sh` passes from the workstation (acceptance) | Full run against the lab: Sprints 1 and 2 first (T113's browse check within it), then Sprint 3's reads and writes | Pass in 2 min 14 s | 2026-11-18 | this ticket's PR |
| ...and in the Jenkins verify stage (acceptance) | On the lab host as bot with `MINI=local`, from this branch, with Jenkins' gitops checkout | Pass: reads only, the writing checks SKIP | 2026-11-18 | this ticket's PR |
| A scripted purchase ends paid with a balanced ledger and two emails (T075) | `verify_purchase.py`: the verify seller lists an item, the verify buyer checks out through the BFF, Stripe confirm with `pm_card_visa` | Pass: `paid` 2.2–3.3 s after confirming; ledger platform 50 + seller 450 = 500 cents; buyer's and seller's emails in Mailpit; the item `sold` | 2026-11-18 | this ticket's PR |
| A declined card releases the item (T075) | Same, `pm_card_chargeDeclined` (Stripe 402) | Pass: order `failed` (`card_declined`), the item available again, no email; the item deleted afterwards | 2026-11-18 | this ticket's PR |
| A message Notifications cannot read dead-letters live (open since 3.6) | A malformed `order.paid` published from the Orders pod with Orders' own RabbitMQ user | Pass: rejected into `notifications.orders.dead`. The five-failure path (row `dead_lettered`) stays checked in tests against RabbitMQ 4.3.4 | 2026-11-18 | this ticket's PR, app #22 |
| No item is sold twice (T058, SC-003) | `make loadtest-double-sell ENV=dev` on the lab host: 1,000 simultaneous checkouts by the verify buyer on 100 fresh items, winners confirmed with `pm_card_visa`, paid orders counted per item in Orders' database | Pass, twice: exactly 100 payment pages (one per item), 900 refused `not_available`, no errors, 100 items sold once, none twice; 13.9–17.0 s for the 1,000 attempts | 2026-11-18 | the load-test app PR |
| The verify buyer exists (T075, T058) | Terraform Secret `verify-buyer`, the seed job's run after a requested `seed-dev` sync | Pass: `POST keycloak/users/verify-buyer -> 201`, no Stripe account, no listings | 2026-11-18 | infra #58, gitops #70, app #27 |
| Sprint 2's seeded check survives purchases | Seeded listings counted on the demo sellers' pages, available and sold | Pass: 50 seeded listings (48 in search, 2 sold) | 2026-11-18 | this ticket's PR |
| Memory checkpoint 1 | Prometheus working sets through the API server proxy, as T032 and T119; `docker stats`; `memory_pressure` | Pass: pods 8.23 GiB (24 h median 8.18, p95 8.56, peak 8.80), node 9.17 of 11.91 GiB, lab host 56% free; p95 under the 10 GiB trigger, no lever pulled | 2026-11-18 | [sprint3_retro.md](../sprints/sprint-3/sprint3_retro.md#memory-checkpoint-1) |

## Sprint 4

### Ticket 4.1: Rebuild from Git (T076–T079, T110)

| Check | How | Result | Date | Evidence |
| --- | --- | --- | --- | --- |
| Postgres recovers from the Barman Cloud Plugin archive (spike) | On `sv-spike`: destroy the cluster, its Backups and volume, then recover from the archive into a new archive name, with the lab's own manifests | Pass: ready in 239 s, all data back, roles and `Database` objects applied again | 2026-11-19 | [spikes.md](../sprints/sprint-4/spikes.md) |
| The restore mode is a committed file per environment (T076, T110) | `restore.yaml` in each `gitops/platform/postgres` environment overlay and for `keycloak-db`: `initdb` naming the archive in use, switched to recovery only by pull request; no Terraform variable | Pass: used by both drills (gitops #73 to `-r1`, #77 to `-r2`) and set back to `initdb` (gitops #74, #78) with no restarts | 2026-11-20 | gitops #72, #74, #77, #78 |
| The runbook covers destroy, rebuild and the restore switch (T078) | `docs/runbooks/rebuild.md` followed by both drills | Pass: what survives, the restore PR, the drill, failure cases, drill results | 2026-11-30 | infra #61, this PR |
| The `rebuild-drill` stage runs with two approvals and records its times (T077) | Jenkins build 41 with REBUILD_DRILL | Pass for the stage: preflight, destroy, the pause for the restore PR, apply, data check and timings as artifacts. The purchase failed on the seed job's race; fixed and re-checked | 2026-11-19 | infra #62, build 41; fixes app #29, infra #63, gitops #76 |
| Empty host to a working purchase in under 30 minutes (T098, SC-004) | Jenkins build 43 with REBUILD_DRILL, `-r1` to `-r2` | **Partial**: 24 min 2 s, all data back, purchase 9 of 9. Two hand steps (the destroy timed out on namespace deletes and was finished by hand; one RabbitMQ Permission needed deleting); both fixed since | 2026-11-20 | [rebuild.md, drill results](runbooks/rebuild.md#drill-results); infra #64, #65, gitops #79 |
| Restart keeps everything (T079, SC-008) | `make down` then `make up` on the lab host as `bot`; pod start times and readiness; orders, listings, Keycloak users and Grafana dashboards counted before and after; Prometheus queried for samples from before the stop; `verify_sprint3.sh` with `SKIP_LOADTEST=1` | Pass: healthy 74 s after `make up` (target 10 minutes); all counts unchanged (322 orders, 378 listings, 10 + 4 users, 25 dashboards); verify seller and buyer sign in and a purchase ends `paid` (91 passed, 0 failed) | 2026-11-30 | [sessions.md](../sprints/sprint-4/sessions.md) |

### Ticket 4.2: Traffic (T088–T091)

Times are UTC; the first full cycle, 2026-12-01 00:15–02:15 UTC, was the evening of 2026-11-30 on the US East Coast. Read-only: Prometheus through the API server's service proxy and `psql` in `pg-1`.

| Check | How | Result | Date | Evidence |
| --- | --- | --- | --- | --- |
| 50 synthetic buyers exist and the generator reads their sign-ins from a Secret (T090) | Secret `traffic-users` in sv-dev from Terraform through Jenkins; the seed job creates the users | Pass: 50 buyers (`synthetic-buyer-01` to `50`, buyers only: Payments allows one Stripe account per user and sellers are onboarded by hand), the seed reports 54 users | 2026-11-30 | infra #69, app #30 |
| The generator runs headless in dev on a daily-shaped curve (T089, T091, FR-022) | BFF request rate per minute (`http_server_request_duration_seconds_count`, `/healthz` and `/metrics` left out) in 10-minute steps over one 120-minute cycle | Pass: 58/min at 10 minutes, a peak of about 275/min from 50 to 70 minutes, 97/min at 120 minutes; 1 replica, 0 restarts in 3 h 27 min, at most 51 MiB working set | 2026-11-30 | gitops #80–#82, app #30 |
| Browsing, searching and buying through the BFF cause no errors (T088) | Requests by service and status class over the cycle | Pass: BFF 21,286 2xx, 385 3xx (244 sign-in redirects, 141 from the restocker's 47 create, photo and publish forms), 0 4xx, 0 5xx; no 5xx in any service; Listings' only 4xx were 2 `GET /sellers/{sub}` 404s, which the BFF handled (no BFF 4xx); BFF 95th percentile 11 ms over all routes | 2026-11-30 | Prometheus |
| Purchases, declines and expiries reach Orders, Payments' ledger and Notifications (T088) | Orders created in the cycle by status and reason; each paid order's ledger entries in Payments against `round_half_up(amount × fee_pct / 100)`; `notifications_emails_total` by template | Pass: 67 orders, 45 paid, 10 `card_declined`, 12 `payment_canceled` (left unpaid); 45 of 45 paid orders have a platform and a seller entry that match the fee, 0 mismatched; 45 buyer confirmations and 45 seller emails; outbox empty; creation to paid 95th percentile 3.3 s; the oldest pending order 8 minutes old (under the 10-minute hold) | 2026-11-30 | Prometheus, `orders` and `payments` databases |
| Orders' expiry cancels the PaymentIntent through Payments (open since Ticket 3.5) | Orders left unpaid by the generator, followed in the Orders and Payments logs | Pass: the first two expired at 00:45; Orders called `POST /payment-intents/{id}/cancel`, Stripe answered 200, each order ended `failed` `payment_canceled`; 12 over the cycle | 2026-11-30 | Orders and Payments logs; this table |
| Prod sends no traffic | `traffic` Deployment in sv-prod | Pass: 0 replicas, image tag `unset`, rate 0 | 2026-11-30 | gitops #80 |
| Memory checkpoint 2 (with checkpoint 3: traffic and the log shipper both running) | Prometheus working sets through the API server proxy, as checkpoint 1: `sum(container_memory_working_set_bytes{container!="",container!="POD",pod!=""})` now, and `quantile_over_time` / `max_over_time` over `[24h:5m]`; by namespace and pod; `docker stats` for the node; `memory_pressure` on the lab host | Pass: pods 8.98 GiB now, **24 h median 8.65, 95th percentile 9.06 GiB** (trigger 10), peak 9.24 (checkpoint 1: 8.18 / 8.56 / 8.80); node 9.29 of 11.91 GiB; lab host 59% free. No lever pulled. The generator peaked at 66 MiB. By namespace now: monitoring 2.76 GiB (was 2.10), kube-system 2.16 (was 1.78; `kube-apiserver` alone about 1.7 GiB median, likely partly Alloy reading logs through the API), sv-dev 1.23, sv-prod 0.92. **Coverage: 226 of 288 five-minute samples**: the lab host was set to sleep after 1 minute idle and slept and woke 393 times overnight, pausing the cluster; set to `sleep 0`, `powernap 0` on 2026-12-02 21:15 UTC | 2026-12-02 | Prometheus; `pmset -g log` on the lab host |
| The token fix holds under traffic (app #33, deployed 2026-12-01 05:25 UTC) | Loki from 05:25 UTC to 2026-12-02 21:09 UTC: `token_expired` lines, "trying once with a new one" retries, BFF `/checkout/{listing_id}` responses by status | Pass: 0 `token_expired`, 0 retries; 5 checkout 503s of 645, none from tokens: 2 were the explainer's drills (Ticket 4.8, incidents 2 and 5) and 3 were Stripe taking 7–8 s to create a PaymentIntent (`ReadTimeout`, fixed by app #35) | 2026-12-02 | Loki |

### Ticket 4.3: Logs (T125)

| Check | How | Result | Date | Evidence |
| --- | --- | --- | --- | --- |
| Container logs reach Loki from the lab's namespaces without a host mount (T125) | Grafana Alloy (chart 1.16.0, Alloy v1.22.0) as one Deployment with `loki.source.kubernetes`, reading through the Kubernetes API; 10 namespaces | Pass: live since 2026-12-01 02:34 UTC; no hostPath, so `restrict-host-path-pods` needs no exemption; runs as user 473 with capabilities dropped | 2026-12-01 | gitops #83; [spikes.md](../sprints/sprint-4/spikes.md#alloy-pipeline-offline-ticket-43-t125) |
| Labels and fields for searching | Loki label values and a JSON line's structured metadata | Pass: labels namespace, pod, container, service, level (lower case, `unknown` for plain text); `order_id` and `trace_id` as structured metadata | 2026-12-01 | gitops #83 |
| Health and metrics requests are not shipped | Loki, sv-dev, 24 h: lines for `/healthz` or `/metrics` | Pass: 0 lines | 2026-12-02 | Loki |
| One purchase is found by its `order_id` in all five services (SC-005, logs half) | `{namespace="sv-dev"} \| order_id="…"`, counted by service | Pass: order `a9167c52…` (2026-12-01 03:05 UTC): BFF 6, Listings 2, Orders 8, Payments 7, Notifications 5. Again on 2026-12-02 for order `bac9fef2…` (paid by reconciliation): BFF 6, Listings 2, Orders 8, Payments 10, Notifications 6 | 2026-12-02 | Loki; app #31 (Listings logs its `order_id`) |
| Secrets are redacted before they are stored (planted, then live) | Offline: the rendered pipeline in a throwaway `grafana/alloy:v1.22.0` container with two planted secrets (`whsec_…`, `sk_test_…`). Live: every Loki line in the 7-day retention matching `whsec_` or `sk_`/`rk_` test or live keys, each match classified without printing it | Pass: offline, both planted secrets redacted, 5 of 7 sample lines shipped (the health and metrics lines dropped). Live, 700 matching lines over 7 days, **every match a `…REDACTED` marker, 0 raw values** (stripe-forwarder 359, Loki's own query logs 338, Argo CD 2, traffic 1) | 2026-12-02 | gitops #83; Loki |
| Memory checkpoint 3 (the log shipper's cost) | As checkpoint 2 | Pass: Alloy and Loki together 495 MiB at the 24 h 95th percentile (Alloy 211 MiB, Loki 231 MiB now); pods' 95th percentile 9.06 GiB, under the trigger | 2026-12-02 | Ticket 4.2's checkpoint 2 row |
| Loki volume and retention | Loki, 24 h: bytes and lines by service; the volume's size on the node | Pass, no change: 168 h retention, 42 MiB on disk after about 42 hours (about 25 MiB a day compressed) on a 5 Gi volume. Busiest over 24 h: BFF 244k lines (63 MiB raw, the traffic), Argo CD's notifications controller 184k (30 MiB), application controller 82k (about 57 a minute, down from the first day's 350) | 2026-12-02 | Loki |

### Ticket 4.4: Follow one purchase (T084–T087, T114, T123)

| Check | How | Result | Date | Evidence |
| --- | --- | --- | --- | --- |
| One purchase is one trace across every service (T084, SC-005) | `make test-trace ENV=dev` on the lab host (`app/tests/e2e/test_trace.py`): the verify seller lists an item, the verify buyer checks it out through the BFF, the PaymentIntent is confirmed with `pm_card_visa`; once the order is paid and both emails are in Mailpit, Tempo is searched by `order_id` and the trace starting at the BFF's `POST /checkout/{listing_id}` is read | Pass: order `da416ee5-1b8d-445d-adcf-283a15f3b93e`, trace `7c42e35d7c3399999b187bb93ce3bd38`, 52 spans from the BFF, Listings, Orders, Payments and Notifications, including Payments' `payment_intent.succeeded process` span and Notifications' consume span; 22 s. Before the fix the same purchase was two traces, split at Stripe's webhook ([research R9](../specs/001-marketplace-local-cloud/research.md#r9-trace-context-over-rabbitmq)) | 2026-11-30 | app #32 (Payments `2c55444` in dev, migration `0003_traceparent`) |
| Argo CD's notifications controller runs, its Secret from Terraform (T114) | Jenkins apply of infra #70: 1 to add, 1 to change, 0 to destroy; the controller Deployment | Pass: `argocd-notifications-secret` holds the Grafana login from Terraform (never in Git); controller 1/1 | 2026-12-01 | infra #70 |
| A deploy leaves a marker in Grafana and a line in Loki (T086, FR-021) | `argocd admin notifications trigger run` / `template notify` on the lab; then the lines Argo CD wrote on real syncs | Pass: Loki answered 204 and the lines are stored with `app`, `service`, `version` and `revision`; the trigger fires once per sync operation (gitops #86, after the first version marked every app on each gitops commit; the 77 false Grafana annotations from 2026-12-01 03:12–03:37 UTC were deleted, the 3 real ones kept). On 2026-12-02 the incident drills' syncs were each recorded, e.g. `app=orders-dev service=orders revision=35b6c42` | 2026-12-02 | gitops #85, #86; Loki `{service="argocd-notifications"}` |
| Grafana links logs and traces both ways (T085) | In Grafana's Explore: a paid order's Orders log line (`trace_id 092db85c…`), its TraceID link, then the trace's Related logs | Pass: the log line's **TraceID → Tempo** link opened its trace (BFF `POST /checkout/{listing_id}`, 53 spans across 5 services, 4.31 s); the trace's **Related logs** opened Loki with `{namespace=~"sv-.+"} \| trace_id="092db85c…"`, 24 lines | 2026-12-02 | gitops #85 |
| A checkout-path dashboard with deploy markers (T087, core) | Grafana, dashboard "Checkout path" (`sv-checkout`), sv-dev, last 24 h: every panel, and the deploy annotations | Pass: all panels show data (BFF checkouts 1.11/min, 0% server errors, p95 469 ms; each purchase step; emails; Stripe webhooks by status); the 30 queries were run against Prometheus before merging. Deploy markers at today's syncs, e.g. 21:44:21 "Deployed payments-dev 11337ca7f946" tagged `deploy`, `service:payments`, `version:11337ca7f946`, `env:sv-dev`. Loaded by the sidecar from a ConfigMap, synced by Application `grafana-dashboards`. Per-service RED dashboards deferred with the full T087 | 2026-12-02 | gitops #97 |
| SLOs are written down and on a dashboard (T123, core) | `docs/slo.md`: browse and checkout, availability and latency, measured at the BFF as request ratios over a rolling 7-day window (research R22); the checkout dashboard's SLO row; values read from Prometheus | Pass for the document and the dashboard row: browse availability 99.9996% and ≤ 250 ms 99.99% (objectives 99.9%, 99%); checkout ≤ 2.5 s 98.2% (95%); **checkout availability 97.89% against 99%: the week's error budget is spent (−111%)**, by the Dec 1 token incident, until it leaves the window on Dec 8. Recording rules, burn-rate alerts and the timed fault are **deferred** (Sprint 5) | 2026-12-02 | this PR; gitops (SLO row) |
| Tempo stays up under traffic (gitops #100) | On the lab, 2026-12-07: `tempo-0`'s start time and restart count; Prometheus `max_over_time(container_memory_working_set_bytes{pod="tempo-0",container="tempo"}[3d])` | Pass: 0 restarts in 3 days 21 hours (the pod started at 01:26:29 UTC on 2026-12-04, 3 min after #100 merged), against 12 restarts in 24 h before; peak working set 954 MiB, now 782 MiB, against a 1 GiB limit. The margin is thin: the platform restart alert carried into Sprint 5 would catch a regression | 2026-12-07 | gitops #100 |

### Ticket 4.5: Safe releases (T081, T082, and T122 to Audit; Deny and the BFF `preStop` in Sprint 5)

| Check | How | Result | Date | Evidence |
| --- | --- | --- | --- | --- |
| A base image with a known critical CVE fails Trivy and publishes nothing (T081) | Throwaway draft app #38: Notifications on `python:3.12.0-slim-bookworm` (Debian 12.2); the `build` workflow's Trivy step (critical, fixed only); GHCR checked for the scanned tag | Pass: 13 critical findings with fixes (libexpat1 CVE-2024-45491 and -45492, Kerberos CVE-2024-37371, libssl3/openssl, libgnutls30, perl-base) failed the job; GHCR login and push skipped; the scanned tag 404 in GHCR (control tag 200). Trivy runs before Push in the same job, so on `main` the job ends before anything is published; a merge to `main` was not tried. PR closed unmerged, branch deleted | 2026-12-04 | [evidence.md](../sprints/sprint-4/evidence.md#t081-a-vulnerable-base-image-cannot-ship-2026-12-04), app #38 (closed) |
| A prod promotion is rolled back by `git revert` through prod-gate, timed (T082) | BFF promoted to prod by the promote workflow (gitops #102, approved); then #103 reverts it, approved and merged; a watcher polling every 2 s plus Argo CD's operation state and the pods' timestamps | Pass: **2 min 18 s** from merge to both prod pods on the previous image (`c06b578`), 1 min 55 s of it Argo CD polling Git; the swap 23 s. Approval and merge took 4 min 3 s. One 504 in six requests during the swap (no `preStop` delay on the BFF; fix with the rest of 4.5) | 2026-12-04 | [evidence.md](../sprints/sprint-4/evidence.md#t082-rolling-back-a-prod-promotion-by-git-revert-2026-12-04), gitops #102, #103 |
| Every image pushed from `main` is signed and carries its SBOM (T122) | App #39 adds to `build.yml`, after Push: syft SBOM (SPDX) of the pushed digest, `cosign sign` and `cosign attest --type spdxjson` by digest (keyless, GitHub OIDC), then `cosign verify` and `verify-attestation` against `build.yml@refs/heads/main`. Merging it rebuilt all seven images (build run 47954684439) | Pass: all seven built, scanned, signed, attested and verified in the run (about 4 s per image for signing). The first full build since the SonarCloud token was renewed: the scan passed for all seven | 2026-12-08 | app #39 |
| The signatures and SBOMs are in GHCR, checked outside the workflow | Each pushed digest's cosign v3 referrers index (`sha256-<digest>` tag) read anonymously from GHCR | Pass: all seven have exactly two referrers, the signature bundle (`https://sigstore.dev/cosign/sign/v1`) and the SPDX attestation (`https://spdx.dev/Document`). GHCR does not serve the OCI referrers API, so cosign uses the tag | 2026-12-08 | run 47954684439 |
| Dev runs the signed images | The seven deploy PRs the run opened (gitops #104 to #110); sv-dev Deployments' images and readiness | Pass: all seven merged on their own; bff, listings, notifications, orders, payments and traffic on `cf19e8918cc3`, ready (seed is a Job, run on demand); about 5 min from the run's end | 2026-12-08 | gitops #104–#110 |
| Admission checks app images' signatures and SBOMs, in Audit (T122) | `policies/verify-image-signatures.yaml` (`ImageValidatingPolicy`): pods in sv-dev and sv-prod, images under `ghcr.io/rclaye/` except the mirrored `stripe-cli`; `failurePolicy: Ignore`, `mutateDigest: false`, pods only. Before merge, a copy scoped to a throwaway namespace admitted a signed image, an unsigned one, `rabbitmq` and `stripe-cli`; then the Kyverno log and Loki | Pass: signed dev BFF verified (signature and SBOM) and admitted in 4.6 to 5.3 s; unsigned prod BFF admitted and logged `no signatures found`, found in Loki by `{namespace="kyverno"} \|= "image verification failed"`; `rabbitmq` and `stripe-cli` not checked; image references unchanged. Live 2 min 15 s after merge, Ready, Audit only; Kyverno and every app healthy | 2026-12-08 | gitops #111 |
| CI's policy check still passes with an image policy in `policies/` | `scripts/policy-check.sh` now runs `kyverno apply` with the `ValidatingPolicy` files only (the image policy needs the registry and Sigstore) | Pass: the `policy` job passed on gitops #111 | 2026-12-08 | gitops #111 |
| The BFF waits 5 s before stopping, so a swap drops no requests (T082 follow-up) | `lifecycle.preStop.sleep` (Kubernetes' own sleep action) in the BFF's dev overlay (gitops #112), then prod's (#113, through prod-gate). In dev, about 10 requests a second through the ingress during `kubectl rollout restart`, twice before and twice after | Pass in dev: before, 6 and 8 failed requests per restart (502s and dropped connections, of about 640); after, 0 of 634 and 0 of 639. Prod: both pods rolled out with the wait 3.5 min after #113 merged, Synced and Healthy; prod has no traffic, so its swap was not measured under load. Kept out of `base/`, because prod-gate only watches `overlays/prod/` | 2026-12-08 (dev), 2026-12-11 (prod) | gitops #112, #113 |
| The signature policy reports unsigned app images (T122, Audit) | The first new pods after #111: the dev traffic generator from app #34's build, then prod's BFF pods from #113; Kyverno's log in Loki, `{namespace="kyverno"} \|= "image verification failed"` | Pass: the dev traffic image, signed by its build (`sv-traffic@sha256:33f98e2a667e…`), was admitted with no finding; prod's two new BFF pods each logged one finding for the unsigned `sv-bff:c06b578…`, and were admitted, as Audit should. Prod is signed once its BFF is promoted from a signed build | 2026-12-11 | gitops #111, #113, #114; app #34 |

### Ticket 4.8: AI incident explainer (T126)

| Check | How | Result | Date | Evidence |
| --- | --- | --- | --- | --- |
| One real incident explained end to end before any code was kept (spike) | The 2026-11-30 Stripe signing-secret change replayed in sv-dev as the practice incident (wrong for 1 min 49 s, restored exactly); evidence gathered from Loki and Tempo, explained by candidate local models | Pass: the order paid by reconciliation 6 min 49 s late, explained right ×3 by the chosen model; kept apart from the scored five and re-run in round 2 as a regression check | 2026-12-01 | [evidence.md](../sprints/sprint-4/evidence.md#t126-ai-incident-explainer-scorecard-2026-12-01-and-2026-12-02) |
| The model runs locally, chosen by measurement | Ollama on the workstation; three candidates, 3 runs each on the practice incident's saved evidence | Pass: `qwen3.5:4b` (4.0 GB, Apache 2.0), right ×3, 18.8 s, about 4.3 GB; `gemma4:e4b-it-qat` hedged; `qwen3.5:9b` gave no answer within 120 s. No hosted API, no key | 2026-12-01 | [evidence.md, the model](../sprints/sprint-4/evidence.md#the-model) |
| At least 5 labelled incidents explained with cited evidence, scored against labels written first | Five incidents caused on purpose in sv-dev (a declined card, Payments at 0, Notifications at 0, a silent forwarder, a bad deploy through gitops #92/#93); one run per incident per design; Richard confirmed each score | Pass: v1 **0 right, 4 partly right, 1 wrong**; round 2 (generic collector fixes written down first, same labels, evidence as of v1's capture) **2 right, 3 partly right, 0 wrong**; every answer within 60 s, no invented citations; misses and known limitations published | 2026-12-02 | [evidence.md](../sprints/sprint-4/evidence.md#round-2-collector-fixes-same-labels), infra #75 |
| A planted secret never reaches the prompt or saved output | `tools/explainer` tests in CI: one fake value of each kind (webhook and Stripe secrets, restricted and publishable keys, client secret, JWT, bearer token, password and token fields, email) planted in the evidence, including echoed back by a fake model | Pass: none reaches the prompt or a saved file; the prompt is checked again just before sending | 2026-12-02 | app #36 (`explainer tests` job) |
| The explainer only reads, and nothing leaves the two machines | Tests: every request the tool can make, against a fake lab | Pass: only GETs to loopback addresses and `POST /api/chat` to the local Ollama are allowed; anything else is refused before a connection opens; the lab is reached through the session's loopback SSH tunnel | 2026-12-02 | app #36 |
| The finished tool is the design that was scored | The tool's prompts against the round-2 design's for all six saved orders; a live rerun on incident 4 | Pass: identical byte for byte; the rerun gave the same answer in 22.0 s, model at 4.36 GB. Cost $0 | 2026-12-02 | app #36; [evidence.md](../sprints/sprint-4/evidence.md#safety-checks-tests-in-toolsexplainer-run-in-ci) |

### Ticket 4.7: Gate 1 (T100, T101, T121)

| Check | How | Result | Date | Evidence |
| --- | --- | --- | --- | --- |
| `verify_sprint4.sh` passes from the workstation (T100, core) | Full run 2026-12-02 23:47 UTC: `verify_sprint3.sh` (Sprints 1–3 with the purchase, decline and T058) then Sprint 4's checks: traffic, memory, logs by `order_id`, redaction, deploy events, one trace across 5 services, Grafana links and dashboard, SC-002 over the hour before the load test, the trace test, the explainer's tests | Pass, exit 0 in 2 min 16 s: checkout p95 0.64 s (SC-002), pods' 24 h p95 9.02 GiB, T058 100 payment pages and 900 refused with 0 errors (SC-003), new purchase one trace across 5 services. **Found on the first run (22:43):** Listings OOMKilled at 512 Mi during T058's burst, 546 checkouts answered 503; fixed by capping Tomcat at 50 threads in dev (gitops #99): 0 restarts, peak 444 MiB in the rerun. Jenkins (`MINI=local`, reads only) runs it once merged | 2026-12-02 | this PR; gitops #99 |
| `verify_sprint4.sh` passes in Jenkins (T100) | The `infra-terraform` build's verify stage, `MINI=local`, reading only: Sprints 1 to 3, then Sprint 4's checks | Pass, twice: builds #64 (started by infra #84's merge) and #65, both `No changes.` from Terraform and 79 pass, 9 skip, 0 fail; each sprint's "verification passed". Sprint 4: 53 checkouts in the hour, pods' 24-hour 95th percentile 9.14 GiB, one order found by `order_id` in all five services' logs and as one trace, no unredacted Stripe secret, 13 deploy events in 7 days, checkout p95 0.89 s. The 9 skips write to sv-dev or need the local model, so they run from the workstation only (passed there 2026-12-02). First the `lab-host` agent had to be brought back: it stayed "launching" with an empty log, through two relaunches, while the lab host and SSH were fine; a safe restart of the controller (up since 2026-11-10) cleared it | 2026-12-11 | Jenkins `infra-terraform` #64, #65 |
| ADRs 0003 to 0005 (T101, part) | Stripe through the CLI forwarder, namespaces not clusters, CloudNativePG with the Barman Cloud Plugin; each number checked against its measurement before merging | Pass: platform layer 6.8 GiB against 2.2 GiB for both environments, the 24 min 2 s rebuild, the reconciliation delays of 6 min 49 s and 6 min 33 s. ADRs 0006 and 0007 deferred with the rest of T101 | 2026-12-02 | infra #79; [docs/adr](adr/) |
| The front-door README links each measured number to its row (T121) | Infra README rewritten: status at Gate 1, the lab diagram, the change path, the explainer and its scorecard, a Measured table linked to this log; app and gitops READMEs link the case study | Pass: merged; since 2026-12-11 the case study link (`rclaye.github.io/sorted-vintage.html`) answers 200 and "How this was built" is Richard's own planning text, the same on the site and in the README (infra PR for Sprint 4 close) | 2026-12-03 | infra #80, app #37, gitops #101 |
| The publication is live (T121) | From outside, 2026-12-11: the portfolio site and the case study page; the README links to it from the infra and app repos; the page's sections and text | Pass: `rclaye.github.io` and `sorted-vintage.html` answer 200; both README links resolve; no draft text on the page; "How this was built" is the planning version. The gitops README has no case study link. The LinkedIn post is Richard's, outside this log | 2026-12-11 | the portfolio site, infra and app READMEs |

## Sprint 5

### Ticket 5.1: Signed all the way to prod (T122, the prod-gate gap)

| Check | How | Result | Date | Evidence |
| --- | --- | --- | --- | --- |
| Prod's BFF runs the signed build, and its swap drops no requests | Promote workflow for `bff` (gitops #115, approved in prod-gate); during the rollout about 10 requests a second to `prod.sortedvtg.lan` through the ingress, status codes counted; the deployment polled every 5 s | Pass: 2,277 requests, 0 failed (no 5xx, no dropped connection); for about 18 s the old stub (401) and the new BFF (200) answered side by side. Merged 03:52:14 UTC, Argo CD synced 03:54:28, both pods ready on `cf19e89` at 03:55:00 (2 min 46 s). The first prod measurement of the 5 s `preStop` (dev: 6 to 8 failures before it, 0 after). Kyverno verified both pods' signatures, 0 findings | 2026-12-12 | gitops #115 |
| Prod's Listings runs the signed build | Promote workflow for `listings` (gitops #116); then the pod's log, Flyway's history in prod's database, the home page and a search through prod's BFF | Pass: ready about 4 min after merge (12 s of Java startup); Flyway applied `V2__reservations` (56 ms), prod at version 2; no warning or error; `/` and `/search` 200; signature verified, 0 findings. Rollback stays a plain revert: the old version (`fef2710`) ignores migrations it does not know | 2026-12-12 | gitops #116 |
| Prod's Payments runs the signed build | Promote workflow for `payments` (gitops #117); then Alembic's revision in prod's database, 5.5 min of the pod's log (past its first 5-minute Stripe reconciliation), the prod forwarder | Pass: ready 2 min 16 s after merge; prod's database `0001_connect` → `0003_traceparent`; 42 INFO lines, no warning or error; no Stripe events in prod in that time (no traffic); signature verified, 0 findings. Rollback is two steps, not a plain revert (the old image only knows `0001`): [promote-and-roll-back.md](runbooks/promote-and-roll-back.md#payments-roll-back-the-database-first) | 2026-12-12 | gitops #117 |
| Every app image running in sv-dev and sv-prod is signed | The images of every pod in both namespaces, `ghcr.io/rclaye/*` except the mirrored `stripe-cli` | Pass: dev bff, listings, notifications, orders, payments, seed at `cf19e89` and traffic at `806e160`; prod bff (2), listings, payments at `cf19e89`; all built and signed on `main`. Orders and Notifications are at 0 in prod. Deny follows after a day with no Audit finding | 2026-12-12 | gitops #115–#117, app #34, #39 |
| prod-gate asks for approval when a prod overlay renders differently, `base/` included | `scripts/prod-changes.sh` renders every `services/*/overlays/prod` and `platform/*/overlays/prod` at the merge base and the head; tried on throwaway branches with six changes; then the first run on GitHub's runner | Pass: a README edit and a dev-only change leave prod unchanged; a BFF `base/` change, a BFF prod overlay change and a Postgres prod overlay change are each flagged; an overlay that does not render fails the check. On #118 itself: kustomize's checksum OK, no prod overlay changed, no approval asked. Platform prod overlays (Postgres, RabbitMQ, Garage, Mailpit) now need approval too; `policies/` and `platform/*/application.yaml` are not covered | 2026-12-12 | gitops #118 |

### Ticket 5.2: A lab that tells us (the platform alerts, Tempo, the flaky test)

| Check | How | Result | Date | Evidence |
| --- | --- | --- | --- | --- |
| Firing alerts are seen without opening Grafana | Alertmanager routes every alert to `null` (no email or chat in the lab); the Lab live pane on the workstation reads Alertmanager's API through the API server every 15 s, leaving out `Watchdog` and `InfoInhibitor`, and shows the Jenkins agent as connected or not | Pass: the pane listed the firing `NodeClockNotSynchronising` and, later, the drill's burn-rate alerts, and dropped each when it cleared. The pane is a workstation tool outside the repos | 2026-12-12 | infra #88 |
| A platform pod restarting three times in an hour fires an alert, which clears | `PlatformPodRestarting` (warning): `changes(kube_pod_container_status_restarts_total{namespace!~"sv-.*"}[1h]) >= 3`; one platform container stopped three times by hand (`crictl stop`) | Pass: fired about 40 s after the third restart; cleared at 09:04:38 UTC | 2026-12-12 | gitops #119 |
| `NodeClockNotSynchronising` is a false alarm on the lab's VM, and turned off | The node's clock against the lab host, the lab host against `time.apple.com`; cert-manager's restart history | Pass: the node within a few ms of the lab host, the lab host within 14 ms; the alert reads a sync flag Docker Desktop's VM does not set. cert-manager's 449 restarts stopped on 2026-12-02 at 21:07, when the lab host's sleep was turned off. The rule is disabled in the chart's values, with the reason beside it; it left Alertmanager at 08:23 | 2026-12-12 | gitops #120 |
| Tempo has memory headroom | Limits raised to 1 CPU and 1280Mi (request 384Mi unchanged); before: working-set peak 993 MiB of 1 GiB, RSS peak 799 MiB, `GOMEMLIMIT` 800MiB; after the restart, a trace search over the last 15 minutes, 1–3 hours ago and a day ago | Pass on the day: restarted 08:34:29 UTC with 1280Mi; traces found in all three ranges. The day under traffic is **Open** | 2026-12-12 | gitops #121 |
| A stuck "launching" Jenkins agent has a written fix | The 2026-12-10 incident added to the Jenkins runbook: symptom, a safe restart as the fix, the unproven `.local` lookup cause and what to note next time | Pass (docs) | 2026-12-12 | infra #88 |
| Stopping the agent on purpose raises an alert, and it reconnects on its own | `retentionStrategy: always` is set in `casc.yaml`; the Lab live pane shows the agent's state | **Open**: not tried on purpose, and there is no alert after 15 minutes offline, only the pane's state | | |
| The flaky Notifications test is fixed | `test_a_missing_queue_is_retried_not_fatal` waited for a fixed sleep; a cancel arriving inside a connection attempt could be lost. The consumer now checks for a pending cancel before each retry sleep; the test waits for three counted attempts; a new test swallows the first cancel inside a fake connect | Pass: the new test fails in 5 s on the old code and passes in 0.13 s; suite 111 passed, 3 skipped; 25 of 25 repeated runs pass; deployed to dev as `4b51cb5`, logs clean, emails sending, 0 signature findings | 2026-12-12 | app #40, gitops #122 |

### Ticket 5.3: Alerts that find problems (T087, T123)

| Check | How | Result | Date | Evidence |
| --- | --- | --- | --- | --- |
| The SLIs in `docs/slo.md` are recorded, with fast and slow burn-rate alerts | `slo-burn.yaml`: 16 recording rules (`slo:<sli>:bad_ratio_rate{5m,30m,1h,6h}`) and 8 alerts, fast (14.4×, 1 h and 5 m, critical) and slow (6×, 6 h and 30 m, warning) per SLO; a server-side dry run; the rules replayed over the 7 days before; then the live rule groups | Pass: all 24 rules loaded and healthy; the 7-day replay fires none (a week with no checkout errors), and each ratio returns real values in dev, so "never" is not a query matching nothing | 2026-12-12 | gitops #123 |
| T058's load bursts must not page | The burst's refusals are 303 redirects, not 5xx, so they never count as bad; its latency is measured like any other checkout | Pass by design: the verify buyer is not excluded, because a burst that made checkout fail or slow down would be a real problem | 2026-12-12 | gitops #123 |
| A fault in dev fires the fast-burn alert, and it clears; both timed | The drill in [evidence.md](../sprints/sprint-5/evidence.md#t123-the-burn-rate-alert-drill-2026-12-12): dev Orders pointed at a Payments address that does not exist, the expected result written first | Pass: fast alert fired 24 min 16 s after the deploy (predicted about 15) and cleared about 4 min 10 s after the fix (about 5); slow alert fired at 42 min 46 s and cleared 27 min 13 s after the fix (about 30); no browse alert. Firing was slower than predicted because of the generator's quiet phase and `rate()` missing a new series' first failure | 2026-12-12 | gitops #124, #125 |
| Every service has a RED dashboard, with its deploys marked | `dashboards/red.py` generates one per service (BFF, Listings, Orders, Payments: rate, 5xx share and duration, by route; Notifications: email sends and failures, no duration recorded); each marks only its own deploys (`service:<name>`); all 48 queries run against the lab; then each dashboard opened in Grafana over the drill's window | Pass: the drill shows on Orders and the BFF between two deploy markers, and correctly not on Payments; Notifications shows no emails during it. Display fixes after the first look: a neutral colour for counts, decimals Grafana reads, a shorter note | 2026-12-12 | gitops #126, #127 |

### Ticket 5.4: A new service from the template (T092, T093)

| Check | How | Result | Date | Evidence |
| --- | --- | --- | --- | --- |
| The template generates a service's gitops folder and RED dashboard (T092) | New Copier template `templates/service-gitops` (`base/`, the dev and prod overlays at 0 replicas with tag `unset`, the RED dashboard as a ConfigMap in the dev overlay), its dashboard built from `red.py`; a throwaway service generated from both templates | Pass: both overlays render and pass a server-side dry run on the lab; `set-image-tag.py --first-replicas 1` sets the tag and raises dev to 1 on the generated file; the dashboard equals `red-orders.json` apart from the title's capitals; `--data-file` reuses the app template's answers | 2026-12-13 | app #41 |
| CI creates a new service's SonarQube Cloud project | A step before the scan: 200 means the project exists, 404 creates it (public, main branch `main`), anything else fails the build | Partial: on app #41's run all seven existing projects were found with the real token. The create path first runs on `hello` (T093) | 2026-12-13 | app #41 |

### Ticket 5.5: Success criteria, measured (T094–T097, T101)

| Check | How | Result | Date | Evidence |
| --- | --- | --- | --- | --- |
| SC-002: 95% of checkouts under 2 s at baseline traffic (T095) | The BFF's histograms over 20:30–00:30 UTC (two full traffic cycles, no drill or deploy): `POST /checkout/{listing_id}` and `GET /orders/{order_id}`, counted by bucket; every 15-minute window over seven hours checked too. Details in [evidence.md](../sprints/sprint-5/evidence.md#t095-checkout-latency-at-baseline-traffic-sc-002-2026-12-13) | Pass: about 200 checkouts, 100% within 1 s (92.5% within 0.5 s); about 200 order pages, 100% within 0.5 s; so every checkout completed within 1.5 s; no 5xx. Server-side timings, no 2 s bucket (counted by bucket, not interpolated) | 2026-12-13 | |
| SC-007: Notifications stopped for 30 minutes; every sale completes, every queued email within 5 minutes of recovery (T096) | Dev Notifications at 0 replicas from 01:05:16 to 01:40 UTC; checkouts, orders, webhooks and the queue measured during; Notifications' log and Mailpit after. Details in [evidence.md](../sprints/sprint-5/evidence.md#t096-notifications-outage-sc-007-2026-12-13) | Pass: 32 checkouts and 31 orders (25 paid, 6 declined on purpose) with no error; 26 orders queued; all 52 emails in Mailpit within 2 s of Notifications starting, none lost or doubled; the dead-letter queue unchanged at 7 | 2026-12-13 | gitops #135, #136 |
| ADR-0007: one Kind node, and SSH as the only way in until Tailscale (T101) | Written from research R1 and R2 with Sprints 1–4's evidence; ADR-0001 marked as amended by it | Pass (docs) | 2026-12-13 | infra #89 |
