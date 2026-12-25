# Rebuild the Lab From Git (T078)

How to destroy the lab and bring it back from the three repos, with or without its data. Proven on `sv-spike` before the lab ([sprints/sprint-4/spikes.md](../../sprints/sprint-4/spikes.md)); the timed drill through Jenkins (T077) is below, with its results (T098: 24 min 2 s from an empty host to a working purchase, with two hand steps; build 88 on 2026-12-19: **6 min 55 s with none**).

Run everything on the lab host as `bot`, from `~/Sorted-Vintage/src/sorted-vintage-infra`, with the lab up (`make up`) unless a step says otherwise.

## What survives, what does not

| Survives a destroy | Why |
| --- | --- |
| Garage data in `~/sv-data` on the host: listing photos and the Postgres archives (base backups and WAL) | it is outside the cluster |
| Metrics, logs, traces, Alertmanager's silences and Grafana's own database, in `~/sv-data/monitoring` on the host (since 2026-12-21, T207; not yet proven by a drill, T226) | static `Retain` volumes outside the cluster ([below](#monitoring-data)) |
| Terraform state and `secrets.auto.tfvars` in `~/sv-terraform` | outside any clone |
| Database passwords, Stripe keys, the BFF, Orders, Payments and Listings client secrets, the TLS certificate, Grafana's admin password (once `scripts/secrets/add-grafana-password.sh` has run, T226) | fixed values in `secrets.auto.tfvars`, so restored roles still match their Secrets |
| Stripe connected accounts and PaymentIntents | they live in Stripe's sandboxes |
| Everything in the three repos | Git |

| Lost by a destroy | What brings it back |
| --- | --- |
| The Kind cluster, every pod and volume | `make rebuild`, then Argo CD syncs from Git |
| Postgres data (sv-dev, sv-prod, Keycloak) | **only a restore** (below); without one, the databases start empty |
| Generated values: the `notifications` and `seed` client secrets, the BFF cookie key (everyone signs in again), `verify-seller` and `verify-buyer` passwords, the correlator's webhook token | Terraform makes new ones; keycloak-config-cli writes the client secrets into the realms; the seed job resets the verify users' passwords |
| The correlator's state file (`correlator-data` in `sv-dev`, on `local-path`): change events, log templates and stored verdicts | not kept; it starts empty ([below](#the-correlators-state-file)) |
| Mail in Mailpit, messages in RabbitMQ queues | not kept (an order's event already applied is in the databases) |

## Monitoring data

Prometheus, Alertmanager, Grafana, Loki and Tempo each keep their data on a static PersistentVolume with reclaim policy `Retain` (gitops `platform/observability/persistent-volumes/`, T207). In the cluster the folder is `/var/lab-data/monitoring/<component>`. On the lab host it is `~/sv-data/monitoring/<component>`, through the same Kind mount as Garage. The policy `restrict-host-path-volumes` allows exactly these five volume names, each at its own folder.

- **On a rebuild:** the destroy removes the volume objects, not the folders. Argo CD creates the volumes again from Git. Each is reserved for its component's claim (`claimRef`), so the claim binds to it and the component opens the data that is already there. Nothing is copied by hand.
- **On an empty machine:** Terraform creates `~/sv-data`, and each volume creates its own folder (`type: DirectoryOrCreate`). No folder is made or filled by hand. The history starts empty.
- **Age limits still apply:** Prometheus keeps 7 days or 4 GB, Loki 7 days and Tempo 3 days. Data older than that is gone, with or without a rebuild.
- **There is a gap:** nothing is recorded between the destroy and the moment each component is running again.

### The correlator's state file

The correlator keeps its SQLite file on `correlator-data`, a 256 MiB claim on Kind's `local-path`. It is lost with the cluster, on purpose: it holds derived data (research R2, R5). After a rebuild:

- **Change events come back from Loki.** With no saved position, the correlator reads the last 7 days of deploy events.
- **Log templates start again** from the last hour of logs. In a service's first hour every template counts as `known`, so nothing is flagged as new.
- **Stored verdicts are gone** from `GET /correlations`. The same verdicts written to Loki and to Grafana's annotations are on the monitoring volumes.

### Continuity check, before and after a drill

It proves that data at least 1 hour older than the teardown is still there (SC-006). Every command only reads. Run them on the lab host as `bot`.

**Before** you start the drill. `MARK` is a time 2 hours ago, and each query reads the 10 minutes up to it. The lab must have been up then; if it was not, pick an earlier time when it was.

```bash
MARK=$(( $(date +%s) - 7200 )); echo "MARK=$MARK ($(jq -rn "$MARK | todate"))"
```

```bash
mon() { kubectl --context kind-sorted-vintage get --raw "/api/v1/namespaces/monitoring/services/$1"; }
```

Prometheus, the number of samples of one series:

```bash
mon "kube-prometheus-stack-prometheus:9090/proxy/api/v1/query?query=count_over_time(up%7Bjob%3D%22apiserver%22%7D%5B10m%5D)&time=$MARK" | jq -r '.data.result[0].value[1] // "NO DATA"'
```

Loki, the number of `sv-dev` log lines:

```bash
mon "loki:3100/proxy/loki/api/v1/query?query=sum(count_over_time(%7Bnamespace%3D%22sv-dev%22%7D%5B10m%5D))&time=$MARK" | jq -r '.data.result[0].value[1] // "NO DATA"'
```

Tempo, the ID of one trace:

```bash
mon "tempo:3200/proxy/api/search?q=%7B%7D&start=$(( MARK - 600 ))&end=$MARK&limit=1" | jq -r '.traces[0].traceID // "NO DATA"'
```

If any of them prints `NO DATA`, stop: there is nothing to compare. Otherwise write `MARK` and the three answers in the table.

**After** the drill, once every app is healthy, set `MARK` to the value in the table (`MARK=<epoch>`), define `mon` again, and run the Prometheus and Loki queries again. For Tempo, ask for the same trace by its ID and count its spans:

```bash
TRACE=<trace ID from the table>
```

```bash
mon "tempo:3200/proxy/api/traces/$TRACE" | jq '[.batches[]?.scopeSpans[]?.spans[]?] | length'
```

**Pass:** the Prometheus and Loki counts are the same as before, Tempo returns the trace with at least 1 span, and `MARK` is at least 3,600 seconds before the drill's `destroy_start` time. `NO DATA`, an error or 0 spans is a fail.

| Drill | `MARK` (UTC) | Destroy started (UTC) | Prometheus samples, before / after | Loki lines, before / after | Tempo trace ID, spans after | Result |
| --- | --- | --- | --- | --- | --- | --- |
| T226, not run yet | | | | | | |

## Rebuild without data

```bash
make destroy
```

```bash
make rebuild
```

Both ask before applying. `make rebuild` waits until every Argo CD app is Synced and Healthy. The databases start empty in `initdb` mode; the seed job lists the demo listings again (and creates the users), so dev is usable but has no orders or listings from before. Monitoring data is kept either way.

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
- **Monitoring history is missing after a rebuild**: check that every claim in `monitoring` is bound to its `monitoring-*` volume (`kubectl --context kind-sorted-vintage -n monitoring get pvc`) and that `~/sv-data/monitoring/*` holds data. The verify checks that look back 24 hours or 7 days also pass on what the hour after the rebuild collected, so a pass there is not proof that history was kept. The [continuity check](#continuity-check-before-and-after-a-drill) is.
- **Grafana refuses the password in `grafana-admin`** after a rebuild (Argo CD's and the correlator's annotations fail with 401): Grafana sets the admin password only when it creates its database, and that database survives. The password must be fixed in `secrets.auto.tfvars` before the destroy (`scripts/secrets/add-grafana-password.sh`); without it, Terraform generates a new one. Not proven by a drill yet (T226).
- **A service cannot reach its database** after a restore: compare the role's password with `secrets.auto.tfvars`; the fixed passwords must not have changed between the backup and the rebuild.

## Session stop and start

`make down` and `make up` keep everything (the node's volumes stay), with no restore involved. `make down` first checks, read-only, that every Postgres archive is current. The time from `make up` to healthy is SC-008 (T079), recorded in `sprints/sprint-4/sessions.md`.
