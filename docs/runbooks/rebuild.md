# Rebuild the Lab From Git (T078)

How to destroy the lab and bring it back from the three repos, with or without its data. Proven on `sv-spike` before the lab ([sprints/sprint-4/spikes.md](../../sprints/sprint-4/spikes.md)); the timed drill through Jenkins (T077) is below, with its results (T098: 24 min 2 s from an empty host to a working purchase, with two hand steps; build 88 on 2026-12-19: **6 min 55 s with none**).

Run everything on the lab host as `bot`, from `~/Sorted-Vintage/src/sorted-vintage-infra`, with the lab up (`make up`) unless a step says otherwise.

## What survives, what does not

| Survives a destroy | Why |
| --- | --- |
| Garage data in `~/sv-data` on the host: listing photos and the Postgres archives (base backups and WAL) | it is outside the cluster |
| Terraform state and `secrets.auto.tfvars` in `~/sv-terraform` | outside any clone |
| Database passwords, Stripe keys, the BFF, Orders, Payments and Listings client secrets, the TLS certificate | fixed values in `secrets.auto.tfvars`, so restored roles still match their Secrets |
| Stripe connected accounts and PaymentIntents | they live in Stripe's sandboxes |
| Everything in the three repos | Git |

| Lost by a destroy | What brings it back |
| --- | --- |
| The Kind cluster, every pod and volume | `make rebuild`, then Argo CD syncs from Git |
| Postgres data (sv-dev, sv-prod, Keycloak) | **only a restore** (below); without one, the databases start empty |
| Generated values: the `notifications` and `seed` client secrets, Grafana's admin password, the BFF cookie key (everyone signs in again), `verify-seller` and `verify-buyer` passwords | Terraform makes new ones; keycloak-config-cli writes the client secrets into the realms; the seed job resets the verify users' passwords |
| Metrics, logs and traces in Prometheus, Loki and Tempo | not kept; they start again |
| Mail in Mailpit, messages in RabbitMQ queues | not kept (an order's event already applied is in the databases) |

## Rebuild without data

```bash
make destroy
```

```bash
make rebuild
```

Both ask before applying. `make rebuild` waits until every Argo CD app is Synced and Healthy. The databases start empty in `initdb` mode; the seed job lists the demo listings again (and creates the users), so dev is usable but has no history.

## Rebuild with the data (a restore)

Each database cluster has a committed restore mode in gitops: `platform/postgres/overlays/dev/restore.yaml`, `platform/postgres/overlays/prod/restore.yaml` and `platform/keycloak/db/restore.yaml`. Normally each is in `initdb` mode and names the archive the cluster writes to (`serverName`, today `pg`, `pg` and `keycloak-db`). A restore recovers from that archive and writes to a new one from then on (`pg-r1`, then `pg-r2`, …): a recovered cluster cannot take over the old archive.

The order matters. **Never merge the switch to recovery while the old clusters run**: they would start writing to the new name, and the recovery would miss everything written after that.

1. **Confirm a completed base backup** newer than anything you must keep, for each cluster:

   ```bash
   kubectl --context kind-sorted-vintage get backups.postgresql.cnpg.io -A --sort-by=.metadata.creationTimestamp
   ```

   The newest in `sv-dev`, `sv-prod` and `keycloak` must be `completed`. If not, take one (a `Backup` with `method: plugin` for the cluster) and wait: they take up to 15 minutes. WAL written after the base backup is replayed too, as long as the archiver is current (`make backups-check`).
2. **Destroy:** `make destroy`.
3. **Merge the restore PR** in gitops: in each `restore.yaml`, replace `spec` with the recovery mode written in the file's comment (recover from the current name, archive to the next). Nothing reads it until the cluster exists again.
4. **Rebuild:** `make rebuild`. Each cluster recovers (about 4 minutes on an empty node, plus the first image pull), then the `Database` objects and roles come back with their fixed passwords.
5. **Check it:** run `sprints/sprint-3/verify_sprint3.sh` from the workstation. Previous orders and listings must be there, the verify users must sign in, and **Sprint 1's "continuous WAL archiving working" must pass**.
6. **Return to `initdb` mode** with a second gitops PR: each `restore.yaml` back to `initdb` mode with `serverName` set to the new name. It is harmless on the running clusters (proven in the spike) and makes the next restore start from the right archive.

## The timed drill through Jenkins (T077, SC-004)

Build `infra-terraform` with **REBUILD_DRILL** ticked (not with DESTROY). It runs the restore above with the clock running, one step per stage, using `scripts/lab/rebuild-drill.sh`:

1. **Two approvals**, as for DESTROY. Have nothing else in flight.
2. **Preflight**: every `restore.yaml` on gitops `main` is in `initdb` mode and names the archive its cluster writes to now, each cluster takes a fresh base backup and it completes (so the restore replays minutes of WAL, not the hours since 03:00), `make backups-check` passes, the counts that must survive are saved (sv-dev orders and the newest order, listings in both environments, Keycloak users per realm), and then each cluster closes its open WAL file and waits until the archive holds it, so everything counted is in Garage before the destroy. Writes after that (the traffic generator buys about once a minute) are lost, as in a real destroy: the archive is at most a minute behind (`archive_timeout`).
3. **Destroy**: bootstrap, then cluster.
4. **Pause for the restore PR.** Merge it in gitops (step 3 above), then press *Merged, rebuild*. Stay at the keyboard: the pause gives up after 1 hour and the build ends with the lab destroyed (see below). The stage checks that every file now recovers from the archive in use and writes to a new name; if not, it stops before applying.
5. **Apply**: cluster, then bootstrap, each planned just before it is applied, then wait up to 25 minutes for every Argo CD app.
6. **Data restored**: each cluster archives to its new name with `ContinuousArchiving` True, the newest order is back, and no count is lower than before.
7. **Purchase**: `sprints/sprint-3/verify_purchase.py` (a paid purchase, a declined card, a dead letter) as the verify users, from an app checkout beside the workspace, in a venv at `~/sv-spikes/rebuild-drill` (made from the seed service's pinned requirements the first time).

The build keeps `drill/rebuild-drill.json` and `drill/rebuild-drill.txt` as artifacts: the time of each step and **SC-004, from the start of the apply (an empty host) to the purchase passing, target under 30 minutes**. The destroy and the wait for your merge are reported apart. Then the usual verify stage runs. Afterwards, do step 6 above (back to `initdb` mode on the new names).

Each step can be run by hand as `bot` too, with `SV_GITOPS` (and `SV_APP` for the purchase) set; `check-data` only reads, and `preflight` writes only its base backups.

## Drill results

| Run | SC-004 (apply start to purchase) | What happened | Fixed by |
| --- | --- | --- | --- |
| Jenkins build 41, 2026-11-19 (archives `pg`/`keycloak-db` to `-r1`) | Not reached | Every app healthy 9 min 21 s after the apply started and all data back (215 orders, users), but the purchase failed: the seed PostSync job (backoffLimit 1) reached Payments before its database had recovered, so the verify users kept old passwords; Argo CD showed `seed-dev` Healthy with a Failed operation. A requested `seed-dev` sync fixed it, then the purchase and `verify_sprint3.sh` passed | app #29 (the seed job waits up to 10 minutes for Keycloak, Payments and Listings), infra #63 (the health wait stops on a failed sync), gitops #76 (a new seed image re-runs the seed) |
| T098, Jenkins build 43, 2026-11-20 (`-r1` to `-r2`) | **24 min 2 s, Pass** (target 30): apply 1 min 22 s, apply to healthy 22 min 11 s, purchase 9 of 9 checks | All counts and the newest order back; archiving to `pg-r2` and `keycloak-db-r2`. Two hand steps: the bootstrap destroy failed when the `sv-dev`, `sv-prod` and `keycloak` namespaces took longer than Terraform's 5-minute delete timeout (they did finish), so the rest ran by hand as `bot` in the Jenkins workspace; and RabbitMQ Permission `sv-dev/notifications` failed `vhost_or_user_not_found` (made before its User) and the topology operator never retried, so `notifications-dev` stayed Degraded until the Permission was deleted and the app synced | infra #64 (namespace delete timeouts 15 minutes; cluster plans print summaries only), infra #65 and gitops #79 (Users before Permissions, Ready-based health for both, service apps retry a failed sync). **Not yet proven by a rebuild with no hand steps** |
| Jenkins drill, 2026-12-15 (`-r2` to `-r3`) | Not reached: no timed apply | Preflight passed and the destroy took 5 min 26 s (22:44:40 to 22:50:06 UTC), then the restore-PR pause timed out after an hour with nobody at the keyboard, leaving the lab destroyed. The rebuild that followed: a normal build failed in plan (the bootstrap plan needs the Kind cluster's credentials, which an empty host does not have); after infra #99, build 83 created the cluster and the bootstrap layer, but sv-dev's recovery replayed 15 hours of WAL from the 03:00 backup (about 940 files in the first 6 minutes) and finished at 00:28:36 UTC, so the `platform` sync waiting on `keycloak-db` hit the 10-minute sync timeout and stopped before the Keycloak wave, and `seed-dev` failed waiting for Keycloak. Three hand steps: a `platform` sync, two `seed-dev` syncs; healthy at 00:41 UTC. Every count and the newest order back (13,131 orders, 63 dev users), archiving to `pg-r3` and `keycloak-db-r3`; the next build planned no changes and verify passed | infra #99 (a normal build rebuilds an empty host), infra #100 (preflight takes a fresh base backup), gitops #154 (the `platform` app retries a failed sync; restore files back to `initdb` on `-r3`). **SC-004 still to be proven by a timed drill with no hand steps** |
| Jenkins build 86, 2026-12-18 (`-r3` to `-r4`) | Not reached: the data check failed | No hand steps. Destroy 1 min 54 s, the merge at the pause 1 min 25 s, apply 1 min 1 s, every app healthy **4 min 59 s** later (the fresh base backups: 22 min 11 s in T098). Users all back, but sv-dev had 15,429 orders against 15,430 and 12,381 listings against 12,382, and the newest order was missing: it was written at most a minute before the snapshot, still in the WAL file Postgres had not archived yet (`archive_timeout` 1 minute), and the destroy started a second after the snapshot. The traffic generator, new since T098, writes all the time | infra #101 (preflight closes and archives each cluster's WAL file after the snapshot) |
| Jenkins build 88, 2026-12-19 (`-r4` to `-r5`) | **6 min 55 s, Pass** (target 30), **no hand steps**: apply 1 min 10 s, apply to healthy 5 min 16 s, data check 3 s, purchase 26 s | Destroy 3 min 46 s, the merge at the pause 1 min 13 s (gitops #157). Every count back exactly: 17,431 sv-dev orders and the newest order `180fb688…`, users 1, 63 and 4 per realm; sv-dev listings 13,999 to 14,038 (the seed job's new listings). Preflight's fresh base backups (infra #100) kept every recovery to minutes, and its WAL archive after the snapshot (infra #101) kept the last minute of writes; the `platform` retry (gitops #154) was not needed. Archiving to `pg-r5` and `keycloak-db-r5`; the build ended SUCCESS, so the verify stage after the drill passed too | Open check 4.1 closed |

Session restarts (SC-008) are recorded apart in [sessions.md](../../sprints/sprint-4/sessions.md): healthy 74 s after `make up` on 2026-11-30.

## If something goes wrong

- **A cluster comes up empty and archiving fails** (`ContinuousArchiving False`, Sprint 1's archiving check fails): the restore PR was not merged, or a `restore.yaml` still names an archive already in use. The data is still in Garage. Destroy, fix the file (recover from the archive that holds the data, write to an unused name), rebuild.
- **"no target backup found"** in the recovery pod's log: there was no completed base backup under the name recovered from. Recover from an older archive name that has one, or rebuild without data.
- **A cluster stays in "Setting up primary"** for more than 10 minutes: the new archive name is already in use. Use the next unused name.
- **"a sync failed"** from the wait after a rebuild: an Argo CD sync ended Failed, usually a PostSync hook such as the seed job (the app still reads Synced/Healthy, and nothing retries it on the same commit). Read the hook's log, fix the cause, then sync that app again with the command the error prints. The seed job itself waits up to 10 minutes for Keycloak, Payments and Listings.
- **The drill timed out at its restore-PR pause** (or any destroy left an empty host): merge the restore PR, then build `infra-terraform` with no parameters. With no Kind cluster in the state it plans the cluster only, asks "Rebuild the lab from empty?", and plans and applies the bootstrap layer after the cluster (infra #99). The data comes back as in a drill; run `rebuild-drill.sh check-data` by hand to compare the counts.
- **Monitoring history does not survive a rebuild**: Prometheus, Loki, Tempo, Grafana and Alertmanager keep their data on `local-path` volumes inside the Kind node, not in `~/sv-data`. The verify checks that look back 24 hours or 7 days still pass on what the hour after the rebuild collected, so a pass there is not proof that history was kept.
- **A service cannot reach its database** after a restore: compare the role's password with `secrets.auto.tfvars`; the fixed passwords must not have changed between the backup and the rebuild.

## Session stop and start

`make down` and `make up` keep everything (the node's volumes stay), with no restore involved. `make down` first checks, read-only, that every Postgres archive is current. The time from `make up` to healthy is SC-008 (T079), recorded in `sprints/sprint-4/sessions.md`.
