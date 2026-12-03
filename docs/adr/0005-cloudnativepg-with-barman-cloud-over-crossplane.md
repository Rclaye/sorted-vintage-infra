# ADR-0005: Postgres with CloudNativePG and the Barman Cloud Plugin, not Crossplane

- **Status:** Accepted
- **Date:** 2026-12-02 (decided in research R10, R14 and R16; proven in Ticket 4.1's drills; written up for Gate 1)

## Context

Orders, Payments, Listings and Notifications each need a Postgres database, as does Keycloak. In a cloud deployment they would usually be a managed service (RDS, Cloud SQL), often requested through Crossplane so the database is declared beside the application. In this lab there is no cloud. The databases must:
- run inside the cluster, in each environment's namespace (ADR-0004);
- be declared in Git (ADR-0002);
- survive `make down` / `make up`;
- be restorable after the whole cluster is destroyed (Principle II, SC-004).

## Decision

- **CloudNativePG** runs Postgres: one `Cluster` named `pg` per environment namespace, with a `Database` object per service and an owner role each (passwords in Secrets from Terraform), plus `keycloak-db` in `keycloak` (research R16).
- **Backups use the Barman Cloud Plugin** (CloudNativePG's in-tree backup support is deprecated, research R10). It provides continuous WAL archiving and a daily base backup to Garage object storage on the lab host's disk, outside the cluster, so the archive survives the cluster being destroyed.
- **The restore mode is a committed file per environment** (`restore.yaml`). It normally says "start empty, archive to the current name", and a pull request switches it to "recover from the archive, archive to a new name" (T076, T110). The order of a restore: confirm a completed base backup, destroy, merge the restore PR, apply. Never switch it while the old cluster is running.
- `make down` checks that WAL archiving is current before stopping, and creates no backup itself (research R14).

## Consequences

- **Proven twice in drills:**
  - a recovery became Ready in 239 s with all data back (spike, 2026-11-19);
  - the full rebuild drill went from an empty host to a working purchase in **24 min 2 s** (SC-004, target 30) with every order, listing and account restored (T098, 2026-11-20);
  - a restart kept everything, healthy 74 s after `make up` (SC-008).
- Backups are declarative and visible to Argo CD; there's no backup script to maintain.
- **Each restore needs a new archive name** (`pg` → `pg-r1` → `pg-r2` …). Forgetting the bump is silent except for archiving failing, and Sprint 1's verify check for archiving catches that.
- The operator, the plugin and cert-manager (which the plugin needs) cost memory and three more components to keep current.
- Moving to the cloud later means replacing CloudNativePG with a managed service. The services only see a `DATABASE_URL` from a Secret, so they don't change.

## Alternatives considered

| Option | Why not |
| --- | --- |
| Crossplane composing databases | Its value is provisioning cloud resources; with no cloud it would still need an in-cluster operator underneath, plus its own controllers and providers' memory |
| A plain Postgres StatefulSet with `pg_dump` CronJobs | No point-in-time recovery, scripted restores, and backups Argo CD cannot see |
| CloudNativePG's in-tree Barman backup | Deprecated in favour of the plugin (research R10) |
| A managed database in a cloud free tier | Breaks the $0 recurring budget once the free tier ends, and the lab off between sessions would leave it idle but billed or deleted |
