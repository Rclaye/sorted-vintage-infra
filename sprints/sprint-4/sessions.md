# Sprint 4: lab sessions

Timed starts and stops of the lab (SC-008: from a powered-on lab host, `make up` brings the platform to healthy in under 10 minutes, with the previous session's orders and dashboards still present). Tasks.md files this under `sprints/sprint-3/`; it moved here with the rest of Sprint 3's evidence (sprint4.md, decisions carried in).

## T079: `make down` then `make up`, 2026-11-30

Run on the lab host as `bot`, started from the workstation over SSH, with the lab already up and verified (`verify_sprint3.sh` 92 passed, 0 failed, about 25 minutes earlier).

| Step | Time (UTC) | Result |
| --- | --- | --- |
| `make down` starts | 23:05:52 | Checks WAL archiving for `keycloak/keycloak-db`, `sv-dev/pg`, `sv-prod/pg`: current; waits one `archive_timeout` (60 s); still current |
| Node stopped | 23:08:25 | `lab is down` (2 min 33 s in all, most of it the archive wait and the node's shutdown) |
| `make up` starts | 23:08:25 | Starts the Kind node, waits for the API |
| Argo CD apps Synced/Healthy | 23:09:39 | `all 39 Argo CD apps Synced/Healthy after 63s`; `make up` exits 0 after **74 s** |
| Last pod Ready | 23:09:35 | Every container's start time is after 23:08:25 (none carried over); 0 pods not ready at 23:09:48 |

**SC-008: Pass, 74 s against 10 minutes.**

What survived, compared with counts taken just before `make down`:

| What | Before | After |
| --- | --- | --- |
| Orders in sv-dev (newest) | 322 (2026-11-30 22:33:52) | 322 (2026-11-30 22:33:52) |
| Listings in sv-dev (sold) | 378 (315) | 378 (315) |
| Keycloak users, realms `sv-dev` / `sv-prod` | 10 / 4 | 10 / 4 |
| Grafana dashboards (ConfigMaps / loaded in Grafana) | 25 | 25 / 25 |
| Prometheus samples from before the stop | | `count(up offset 50m)` = 24 series; oldest sample 2026-11-20, retention 7 d |

Accounts still work: `verify_sprint3.sh` with `SKIP_LOADTEST=1` after the restart, 91 passed, 0 failed, 3 skipped (the two known prod skips and the load test): the verify seller and verify buyer signed in through the BFF login form, and a purchase with `pm_card_visa` ended `paid` 3.2 s after confirming.

### For comparison: a cold start after powering the lab host off, 2026-11-30

The lab host was shut down (Docker Desktop quit first) and moved. After power-on and starting Docker Desktop as `bot`, the Kind node started on its own; every pod was Ready and all apps Healthy about 5 minutes after boot, with `orders-dev` the last (Orders, Payments and Notifications restart several times while Postgres, RabbitMQ and Keycloak come up). Not a T079 run (no `make up`), but inside SC-008's 10 minutes too.

Three things needed a hand after that cold start, none of them in the cluster:

- The Jenkins agent `lab-host` had to be launched again from the controller's Nodes page.
- `bot`'s infra clone was 4 commits behind `main`, so the verify script's Terraform check planned from old code and reported changes pending; fast-forwarded to `7c228c1`.
- The Stripe CLI's signing secret had changed in both sandboxes, so Payments refused every payment event (`SignatureVerificationError`) and a scripted purchase stayed `pending`. The new secret (`stripe listen --print-secret` inside each forwarder pod, compared by hash) went into `secrets.auto.tfvars`; the bootstrap apply changed only the two `stripe` Secrets; Payments restarted in both namespaces. The stuck order then reached `paid` through reconciliation.
