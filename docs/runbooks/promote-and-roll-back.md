# Runbook: promote to prod, and roll back

How a service's image moves from dev to prod, and how to undo it. Git is the only way in (ADR-0002): nothing here changes the cluster directly, except the database step for Payments, which runs inside the service's own pod.

## Promote

1. Check the dev image is signed: since app #39 every image built on `main` is. Its cosign referrers index in GHCR (tag `sha256-<digest>`) has two entries, the signature and the SPDX SBOM.
2. Check prod has what the new image reads: render both overlays and compare (`kustomize build services/<name>/overlays/dev` and `.../prod`); every Secret a `secretKeyRef` names must exist in `sv-prod`.
3. Check the image's database migrations since prod's version, and decide how a rollback would work (below) **before** promoting.
4. Run the promote workflow (Actions → promote → the service name, or `gh workflow run promote.yml -f service=<name>` in the gitops repo). It opens a pull request that copies the dev tag into `services/<name>/overlays/prod/kustomization.yaml`.
5. Approve the run in prod-gate (the GitHub Environment `prod`), then merge the pull request.
6. Argo CD applies it on its next poll of Git, about 3 minutes. Check the pods are ready on the new tag, the log has no errors, and Kyverno verified the signature (`{namespace="kyverno"} |= "<image>"` in Loki: `verifying cosign image signature`, no `image verification failed`).

Measured on 2026-12-12 (gitops #115–#117): merge to ready 2 min 16 s to 4 min; the BFF's swap under steady requests dropped none.

## Roll back

For most services, revert the promotion's merge commit in the gitops repo (`git revert`), open the pull request, approve it in prod-gate and merge. Measured in T082: 2 min 18 s from merge to every prod pod on the previous image, most of it Argo CD's poll.

That only works if the previous image still starts against the database the new one left behind:

- **Listings** (Flyway): yes. Flyway's default ignores applied migrations the older image does not know, and Listings' migrations so far only add.
- **Payments** (Alembic): **no**. Payments runs `alembic upgrade head` at startup and fails on a revision it does not know. Roll the database back first, below.
- **Orders, Notifications** and any new service: check before promoting, and add them here.

### Payments: roll back the database first

Since gitops #117, prod's Payments database is at `0003_traceparent`; the image before it (`0f367d7`) only knows `0001_connect`. To go back:

1. **Know what is lost.** Downgrading to `0001_connect` drops the `payment_intent` and `ledger_entry` tables and two columns on `payment_event`. While prod takes no payments that is nothing. Once it does, a rollback loses payment records: roll forward instead, unless the data is first copied out.
2. **Downgrade, from the running (newer) pod**, on the lab host. The newer image is the one that knows how to undo its own migrations:

   ```bash
   kubectl -n sv-prod exec deploy/payments -- python -c "import os; from alembic import command; from alembic.config import Config; from app.db import make_engine, MIGRATIONS; e = make_engine(os.environ['DATABASE_URL']); c = Config(); c.set_main_option('script_location', str(MIGRATIONS)); conn = e.connect(); c.attributes['connection'] = conn; command.downgrade(c, '0001_connect'); conn.commit()"
   ```

   ```bash
   kubectl -n sv-prod exec pg-1 -c postgres -- psql -U postgres -d payments -tAc "select version_num from alembic_version"
   ```

   The second command should print `0001_connect`.
3. **Revert the promotion** through prod-gate as above. Until it lands, the newer pod keeps running; if it restarts in the meantime it migrates back up to `0003`, so do steps 2 and 3 together.
4. Check the old pod starts and its log says the database is at head.

Not yet rehearsed: try it in dev before prod first takes a payment (Sprint 5).
