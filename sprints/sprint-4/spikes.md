# Sprint 4 Spikes

Each spike runs on a throwaway Kind cluster `sv-spike` (or a throwaway container) on the lab host, with the lab's versions, before the ticket that depends on it changes the lab. `sv-spike` is deleted afterwards.

## Postgres recovery from the Barman Cloud Plugin archive (Ticket 4.1, T076, T110)

**Pass with a design change**, 2026-11-19. Kind node `kindest/node:v1.37.0` (the lab's), cert-manager v1.21.3, CloudNativePG chart 0.29.1, plugin-barman-cloud 0.8.1, Garage v2.5.0 in the same namespace as the cluster, `ghcr.io/cloudnative-pg/postgresql:18.6-system-trixie`; the lab's `ObjectStore` (gzip, `s3://backups/postgres`) and a `Cluster` like `platform/postgres/base` (one instance, a managed role, `archive_timeout`, the plugin as WAL archiver).

| Step | Result |
| --- | --- |
| Source cluster `pg`, `initdb` | Ready in 367 s (mostly the first pull of the Postgres image onto a fresh node) |
| Base backup, `method: plugin` | completed |
| 100 rows before the backup, 25 after, then `pg_switch_wal()` | 125 rows, WAL archived |
| Delete the cluster and its volume (as `destroy` would) | gone |
| **Recover as `pg`, archiving under the same server name** (the plugin's default, the cluster's name) | **never Ready**: "Setting up primary" for over 7 minutes, then abandoned |
| **Recover as `pg`, archiving under a new server name `pg-r1`** (`externalClusters` source: the plugin with `serverName: pg`) | **Ready in 206 s with all 125 rows**, the 25 written after the base backup replayed from WAL; continuous archiving working under `pg-r1` |

Phases seen during the good recovery, which is what Argo CD's health shows meanwhile: "Setting up primary" (about 2.5 minutes), "Waiting for the instances to become active", "Cluster in healthy state".

What it means for T076 and T110:

- **Every restore archives under a new server name.** A recovered cluster cannot take over the archive folder of the cluster it recovers from. So the committed restore mode is per environment and names two things: the server name to recover **from** (the archive in use) and the one to archive **to** from then on (`pg`, then `pg-r1`, then `pg-r2` after the next restore). The next restore recovers from the newest name.
- The cluster keeps its name (`pg`): Services, Secrets and the services' `DATABASE_URL` do not change.
- Same pattern, a separate entry, for the Keycloak database cluster (`keycloak-db`).
- Not seen yet: the managed roles (`orders`, `payments`, `notifications`) after the good recovery (checked only on the failed one), and the `Database` objects adopting the restored databases. Check both when T076 is tried on `sv-spike` with the lab's real manifests, before the lab.
- A first pull of the Postgres image takes minutes on an empty node: the rebuild drill's 30-minute budget (SC-004) must allow for image pulls.

## Postgres restore mode with the lab's own manifests (Ticket 4.1, T076, T110)

**Pass, with one guard needed**, 2026-11-19. On `sv-spike` with the same versions as above: `platform/postgres/base` rendered by kustomize into namespace `sv-dev` (the `Cluster`, its three `Database` objects, the `ScheduledBackup` and the `ObjectStore`), the `pg-*-app` and `s3-backups` Secrets made as Terraform makes them, and a patch per mode.

| Step | Result |
| --- | --- |
| 1. `initdb` mode, as the lab has it | Ready; `Database` objects for orders, payments, notifications applied; the ScheduledBackup's immediate base backup **completed after 576 s** |
| 2. Destroy (manifests, Backups, volume), then **recovery mode** (recover from `pg`, archive to `pg-r1`) | **Ready in 239 s**, all data back (listings 40 rows, orders 7); the three `Database` objects applied again; the roles orders, payments, notifications and listings each **signed in with its Secret's password**; continuous archiving working under `pg-r1` |
| 3. **Back to `initdb` mode** (archive to `pg-r1`) applied to the live recovered cluster | **Accepted, no restart**, data untouched, archiving still working: a bootstrap change on a running cluster is ignored |
| 4. Destroy, then `initdb` mode archiving into the non-empty `pg-r1` (a rebuild that **forgot to bump** the names) | **Came up Ready and empty**; only archiving failed: `ContinuousArchiving False` ("unexpected failure invoking barman-cloud-wal-archive") |

An earlier run of the same spike recovered nothing ("no target backup found"): it destroyed the cluster about 3 minutes after the immediate backup started, before the backup completed. The lab's daily backups do complete (checked read-only in sv-dev, sv-prod and keycloak on 2026-11-19, latest 03:18 UTC), but some took 15 minutes.

What it means for T076, T110, T077 and T078:

- **The restore mode is a committed file per environment** (and one for `keycloak-db`), normally in `initdb` mode naming the archive in use. A restore is one pull request that switches it to recovery from the archive in use to the next name; after the restore, a second one returns it to `initdb` mode on the new name (step 3: harmless on the live cluster).
- **Order of a restore: confirm a completed base backup, destroy, merge the restore PR, apply.** Never merge the switch while the old cluster runs: it would start archiving to the new name and the recovery would miss everything written after that.
- **The drill waits for a completed base backup** newer than the last change it must keep (or takes one and waits, up to 15 minutes) before it destroys anything.
- **A forgotten bump is silent except for archiving** (step 4). Sprint 1's verify check "continuous WAL archiving working", run on every Jenkins build, fails in exactly that state; the runbook says to treat that failure after a rebuild as "restore not done".
- Recovery itself took 3.5 to 4 minutes per cluster on an empty node; with the image pull and the platform, SC-004's 30 minutes looks reachable but has little slack.

## Locust traffic generator, smoke run (Ticket 4.2, T088–T091)

**Pass**, 2026-11-30. Locust 2.47.0 (approved 2026-11-30, pinned `--exclude-newer 2026-11-16`) from a venv on the lab host, 3 minutes against sv-dev through the BFF, before anything was deployed.

| What | Result |
| --- | --- |
| Purchases | 33 paid, 4 declined (402, `pm_card_chargeDeclined`), 2 left unpaid for Orders' expiry |
| Restocker | 20 items listed as the demo sellers |
| Failed requests | 0 |

What it settled for the deployment:

- **Browser path, not service calls:** visitors and buyers go through the BFF as a browser does (the seed job's `LabTransport`, pinned lab certificate), so traffic exercises sign-in, sessions and pages, not just the APIs.
- **No Stripe secret in the generator:** payments are confirmed with the publishable key and the order's client secret, as Stripe.js does.
- **Buyers only:** Payments allows one Stripe account per user and sellers are onboarded by hand, so the 50 synthetic users are buyers; the restocker sells as the existing demo sellers.
- **Quiet logs:** httpx's one-line-per-request logging is off, so Loki doesn't get a line per synthetic request.
- **Later, in the lab (2026-12-02):** the single Buyer was silently signed out when its session expired and never signed in again (every checkout redirected to `/login`, which the generator read as "sold"). Restarted the same day; the fix (sign in again when sent to `/login`) is app #34. The lab host sleeping after a minute idle (memory checkpoint 2) is the likely trigger for the expiry.

## Alloy pipeline, offline (Ticket 4.3, T125)

**Pass**, 2026-12-01. The rendered Alloy configuration (chart 1.16.0, Alloy v1.22.0, released 2026-11-13; Promtail is deprecated) run in a throwaway `grafana/alloy:v1.22.0` container on the lab host with 7 sample log lines, two of them carrying planted secrets.

| Check | Result |
| --- | --- |
| Lines shipped | 5 of 7: the `/healthz` and `/metrics` request lines dropped |
| Planted secrets (`whsec_…`, `sk_test_…`) | Both redacted |
| `level` label | error, info, warn and `unknown` (plain text), all lower case |
| `alloy fmt` on the rendered config | Passes |
| `helm template` and a server-side dry run | Render and accept all 6 objects |

What it settled for the deployment (gitops #83):

- **Logs through the Kubernetes API** (`loki.source.kubernetes`) as one Deployment, not a DaemonSet with a host mount, so Kyverno's `restrict-host-path-pods` needs no exemption. The cost shows at memory checkpoint 2: `kube-apiserver` at about 1.7 GiB.
- **Redaction twice:** the Stripe forwarder blanks its own signing secret, and Alloy redacts `whsec_` and `sk_`/`rk_` keys again before Loki. Seven days later, 0 raw values in Loki.
- **`order_id` and `trace_id` as structured metadata**, not labels, so they don't multiply Loki's streams; `service` comes from `app.kubernetes.io/name`.
- The `{{ }}` in the level template is wrapped in `{{` `}}`, because the chart passes the config through Helm's `tpl`.

## Signed images and SBOMs checked at admission (Ticket 4.5, T122)

**Pass**, 2026-12-04. A throwaway workflow on an app-repo branch (`spike-t122.yml`, run 47259801637, branch deleted) signed one existing image, the dev Notifications image `ghcr.io/rclaye/sv-notifications@sha256:397e1ea9…`, by digest. Then a Kyverno `ImageValidatingPolicy` scoped to a temporary `sv-spike` namespace checked pods against it. No image was built, `build.yml` was not changed, and sv-dev and sv-prod were not touched.

Tools, pinned by commit, each release at least two weeks old: `sigstore/cosign-installer` v4.1.3 (`756fe2d…`) installing **cosign v3.1.4**, and `anchore/sbom-action` v0.24.3 (`66cbf4b…`) running **syft v1.57.2**. The cluster runs Kyverno v1.19.2.

| Check | Result |
| --- | --- |
| Keyless signing by digest (GitHub OIDC, `id-token: write`) | Pass: no key stored; the signature recorded in Sigstore's public Rekor log |
| SPDX SBOM attached as a signed attestation | Pass: 181 packages, SPDX 2.3, `cosign attest --type spdxjson` |
| Where cosign v3 puts them | OCI referrers holding Sigstore bundles (`https://sigstore.dev/cosign/sign/v1` and `https://spdx.dev/Document`), not the older `.sig` and `.att` tags |
| `cosign verify` and `verify-attestation` against the workflow's identity | Pass |
| Kyverno reads cosign v3's bundles (the spike's main risk) | Pass: no fallback to the older format needed |
| Audit: signed and unsigned pods | Both admitted; the unsigned one logged `no signatures found` |
| Deny: the signed image by digest | Admitted in about 4 s (signature and SBOM attestation both checked) |
| Deny: an unsigned image (prod's Notifications, `66c9a8c2…`) | Refused: "the image is not signed by the expected workflow" |
| Deny: the signed image by tag | Admitted, and Kyverno pinned it to its digest (`:22a3ac4…@sha256:397e1ea…`) |
| Deny: the signed image, with the policy expecting `build.yml@refs/heads/main` | Refused: `no matching CertificateIdentity found` |

What it settles for the rollout:

- **cosign v3's default format works with Kyverno 1.19.** Keep the defaults; no `--new-bundle-format=false`.
- **Identity, not just a signature.** The policy names the issuer (`https://token.actions.githubusercontent.com`) and the exact subject `…/.github/workflows/build.yml@refs/heads/main`, so an image signed from a branch or another workflow is refused.
- **In `build.yml`:** after Push, sign by the pushed digest and attest the syft SBOM. The job needs `id-token: write`. Pull requests sign nothing, since they push nothing.
- **Kyverno needs outbound access** to GHCR and Sigstore's TUF and Rekor. The lab already allows this; a closed network would need a mirrored trust root (`trustedRoot`).
- **Admission costs about 2 s per new image digest** (about 4 s against 2 s for a refusal here). Worth watching on rollouts with many pods.
- **The order of rollout:** sign on `main` first, then sign the images already running (or wait until each service redeploys). Only then the policy for sv-dev and sv-prod in Audit, and Deny once the reports show every app image signed. Operator and platform images (CloudNativePG, RabbitMQ, Garage, Mailpit) aren't ours to sign; they stay out of scope, bound by `restrict-image-registry`'s exclusions.
- **What stays behind:** the spike's signature and SBOM remain attached to that one Notifications image in GHCR, and its Rekor entries are permanent. They are harmless: the real policy will not accept the spike workflow's identity.
