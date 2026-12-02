# Research: Sorted Vintage Marketplace on the Local Cloud

**Feature**: [spec.md](./spec.md) · **Plan**: [plan.md](./plan.md) · **Date**: 2026-10-29

Phase 0 of `/speckit-plan`. The Technical Context has no open NEEDS CLARIFICATION items; this file settles the integration questions the plan named (Stripe in a lab with no inbound internet, trace context over RabbitMQ, Kind networking on Docker Desktop) and the risks found while checking them. Items marked **Spike** are decided here but must be confirmed by a test in Sprint 1 before the dependent tasks start.

---

## R1. Kind topology and stop/start sessions

- **Decision**: a single-node Kind cluster (one control-plane node that also runs workloads), not one control plane and two workers.
- **Rationale**: FR-024 and SC-008 need the cluster to survive `make down` / `make up`, which stops and starts the node containers. Kind's maintainers describe restart as working for single-node clusters but failing for multi-node clusters when Docker assigns the nodes different IPs on restart ([kind#2715](https://github.com/kubernetes-sigs/kind/issues/2715)); the known workarounds patch the kubeadm config by hand, which Principle II forbids. On one physical host, extra Kind nodes add no real fault isolation, and dropping them saves about 0.3 GB.
- **Alternatives considered**: three nodes with a script that rewrites node IPs after start (manual repair, fragile); three nodes recreated every session (loses PV-backed state unless every volume is an extraMount, and breaks SC-008's 10-minute start); k3d (restart-safe multi-node, but replaces the tool chosen in ADR-0001).
- **Revisit when**: a Failure Lab scenario needs node failure. Re-test multi-node restart on the Kind version in use then.
- **Spike (Sprint 1, T008, before T010)**: create the cluster, deploy a PVC-backed pod, `docker stop`/`docker start` the node, confirm the API server, the pod and its data return.

## R2. Reaching the lab: ingress ports and Principle VI

- **Decision**: Kind `extraPortMappings` for 80 and 443 with `listenAddress: 127.0.0.1` on the lab host. The workstation reaches `*.sortedvtg.lan` through an SSH local forward (`ssh -L 8443:127.0.0.1:443 lab`) and `/etc/hosts` entries pointing the names at 127.0.0.1. When Tailscale is installed, `listenAddress` moves to the lab host's Tailscale IP.
- **Rationale**: Principle VI says the lab is reachable only over the private Tailscale network. Tailscale was deferred in Sprint 0, so binding to all interfaces would expose the marketplace to the whole local network. Binding to loopback keeps SSH (key-only) as the only way in until Tailscale is installed, then switches to it.
- **Alternatives considered**: bind to `0.0.0.0` (exposes the lab on the LAN); install Tailscale first (blocked by the client problems recorded in the Sprint 0 retro).
- **TLS**: mkcert issues a wildcard certificate for `*.sortedvtg.lan`; the mkcert root CA is trusted on the workstation only. The certificate and key enter the cluster as a Secret created by Terraform from a git-ignored file (same path as the Stripe keys, T012).

## R3. Stripe: one sandbox per environment

- **Decision**: two Stripe test-mode sandboxes, `sorted-vintage-dev` and `sorted-vintage-prod`, each with its own API keys, Connect settings and `stripe listen` forwarder.
- **Rationale**: a `stripe listen` session receives every event for the account its key belongs to. With one shared test account, the dev and prod forwarders would both receive every payment, and each environment would try to apply the other's events. Separate sandboxes keep payments, connected accounts and events independent, which FR-019 requires.
- **Alternatives considered**: one account with an `environment` value in PaymentIntent metadata that each Payments service checks before ignoring the event (works for payments, but connected accounts and `account.updated` events would still be shared, so a seller onboarded in dev would appear in prod).

## R4. Stripe webhooks without inbound internet

- **Decision**: one forwarder Deployment per namespace with two `stripe listen` containers using the same key. One forwards platform snapshot events, `stripe listen --api-key $KEY --events payment_intent.succeeded,payment_intent.payment_failed --forward-to http://payments/webhooks/stripe`. The other forwards connected-account thin events (research R17), `stripe listen --api-key $KEY --all-thin --events-from @accounts --forward-to http://payments/webhooks/stripe-connect`. Payments verifies both with the sandbox's one signing secret, which stays the same across restarts of `listen` ([Stripe CLI listen](https://github.com/stripe/stripe-cli/wiki/listen-command)).
- **Event routing**: with destination charges, `payment_intent.succeeded` and `payment_intent.payment_failed` arrive on the platform stream ([Stripe Connect webhooks](https://docs.stripe.com/connect/webhooks)). Sellers' onboarding status arrives as thin events (`v1.account.updated`, `v1.capability.updated`) from connected accounts.
- **Spike (Sprint 1, T009, done)**: platform events and connected-account thin events are signed with the same secret, so Payments stores one secret per environment. The CLI needs the events named (`--events` or `--all-thin`), and the forward URLs must be a Service name or `127.0.0.1`, never `localhost`, which resolves to `::1` first ([spikes.md](../../sprints/sprint-1/spikes.md)).
- **Rationale**: the CLI makes an outbound connection, so no port is opened (Principle VI).
- **Alternatives considered**: a public tunnel such as ngrok or Cloudflare Tunnel (exposes the lab to the internet); polling Stripe only (adds latency to every sale, though see R5).

## R5. Events missed while the lab is off

- **Decision**: Payments runs a reconciliation loop at startup and every 5 minutes. It lists orders that are `pending` for longer than 2 minutes, retrieves each PaymentIntent from Stripe, and applies the result as if the matching webhook had arrived, through the same idempotent path. The same loop refreshes connected-account status for sellers whose onboarding is incomplete.
- **Rationale**: the lab runs in sessions (Clarification 2026-10-29), and `stripe listen` only forwards events while it is connected, so a payment that finishes as the session ends would otherwise stay pending forever. Reconciliation also covers the edge case "a service restarts mid-checkout".
- **Alternatives considered**: rely on Stripe retries (retries go to registered webhook endpoints, not to a CLI session that is no longer listening); `stripe events resend` at startup (needs the event IDs, which the lab does not have if it missed them).

## R6. Payment UI and synthetic purchases

- **Decision**: PaymentIntents with the Payment Element on a BFF page, not hosted Stripe Checkout. The traffic generator creates the order through the BFF, then confirms the PaymentIntent server-side with Stripe's test payment methods (`pm_card_visa` for success, `pm_card_chargeDeclined` for a share of failures).
- **Rationale**: a headless generator cannot complete a hosted Checkout page; confirming the PaymentIntent with a test PaymentMethod exercises the same webhook, ledger and notification path as a person paying in the browser (User Story 6). Card data never touches the platform (FR-010).
- **Alternatives considered**: Stripe Checkout (simpler page, but the generator would need a browser); a "fake payment" bypass in test builds (skips the real chain the Failure Lab depends on).
- **PaymentIntents** use `automatic_payment_methods` (with `allow_redirects: never` for the generator's server-side confirmation). `payment_method_types` is no longer accepted (T009).
- **Onboarding**: Stripe-hosted onboarding through Accounts v2 Account Links (research R17), with `return_url` and `refresh_url` on `https://<env>.sortedvtg.lan/sell/onboarding`. These are browser redirects, so the lab does not need to be publicly reachable. Test onboarding uses Stripe's published test values (test phone number and verification code, test bank account). Stripe already accepts both the `.lan` and the `https://localhost:8443` URL when creating the link (T009). **Spike (Sprint 2, T052)**: confirm the browser redirect back to the `.lan` host works; if not, use `https://localhost:8443`, which the SSH forward from R2 provides.

## R7. Money arithmetic and the ledger

- **Decision**: all amounts are integer cents. `platform_fee = round_half_up(amount × fee_pct / 100)`, `seller_share = amount − platform_fee`. The PaymentIntent is created with `application_fee_amount = platform_fee` and `transfer_data.destination = seller's connected account`. Two ledger entries are written in the same transaction that marks the order paid.
- **Rationale**: computing the seller's share as the remainder guarantees the entries sum to the amount paid (User Story 2, scenario 5) with no rounding gap, and the fee Stripe applies matches the ledger exactly.
- **Alternatives considered**: separate charges and transfers (more moving parts; destination charges were chosen in the plan); floating-point percentages (rounding drift).

## R8. Checkout consistency across services

- **Decision**:
  - **Reservation**: Listings performs `UPDATE listing SET status='reserved' … WHERE id=? AND status='available'` and inserts a reservation row in the same transaction. Zero rows updated means the item is taken. A sweeper releases reservations past `expires_at` (10 minutes, FR-009).
  - **Inbox in Payments**: the webhook handler verifies the signature, inserts the event (unique on Stripe event ID) and returns 200 at once. A worker applies stored events to Orders with retries, so an Orders outage never loses an event.
  - **Outbox in Orders**: the order state change and an outbox row are written in one transaction; a relay publishes outbox rows to RabbitMQ with publisher confirms. Notifications consumers are idempotent on `event_id`.
  - **Late success**: if a PaymentIntent succeeds after its reservation expired and the listing is no longer reserved for that buyer, Orders marks the order `refunded`, and Payments issues a refund that reverses the transfer and the application fee.
  - **Cancellation**: when a reservation is released for a pending order, Payments cancels the PaymentIntent so a late confirmation cannot succeed. The late-success rule above covers the race where confirmation wins.
- **Rationale**: the conditional update makes the database the single arbiter of item state (SC-003); the inbox and outbox remove the dual-write failures behind the "service restarts mid-checkout" edge case.
- **Alternatives considered**: distributed locks in Redis (another component on a tight memory budget); a saga orchestrator such as Temporal (too heavy for Principle VII).

## R9. Trace context over RabbitMQ

- **Decision**: `opentelemetry-instrumentation-aio-pika` in Orders (publisher) and Notifications (consumer). It writes W3C `traceparent` and `tracestate` into AMQP message headers and continues the trace on consume ([OpenTelemetry aio-pika instrumentation](https://opentelemetry-python-contrib.readthedocs.io/en/latest/instrumentation/aio_pika/aio_pika.html)). The outbox relay must publish under the context saved with the outbox row (the row stores `traceparent`), not the relay's own background context.
- **Rationale**: SC-005 and User Story 5 need one trace from checkout through the email. The outbox moves the publish out of the request, so the context has to be carried in the row.
- **Spike (Sprint 3, contract test)**: assert that the Notifications consume span shares the trace ID of the originating checkout. If the instrumentor creates a span link instead of a parent, extract the context manually in the consumer.
- **Alternatives considered**: a custom header injector without the instrumentor (more code to maintain); trace links only (fails SC-005's single-trace requirement).
- **What the decision missed (found 2026-11-30, T084)**: the queue hop worked as planned (Notifications' consume span is a child, not a link), but a purchase was still two traces. Between checkout and the outbox, the payment goes through Stripe, and Stripe's webhook carries no trace context, so the payment started a trace of its own. The outbox row is written while that payment is handled, so its `traceparent` belonged to the payment, not the checkout. **Fix** (app #32): Payments saves the checkout's `traceparent` on its `payment_intent` row when Orders creates the PaymentIntent (migration `0003_traceparent`), and the inbox worker runs each Stripe event in a `<event type> process` span (CONSUMER) whose parent is that saved context. This covers both webhook and reconciliation events. Orders, Listings, the outbox and Notifications then follow into the checkout's trace. Rows from before the migration keep a trace of their own. `app/tests/e2e/test_trace.py` (`make test-trace ENV=dev`) checks it in dev: one trace, 52 spans, all five services.

## R10. Database backups with CloudNativePG

- **Decision**: use the Barman Cloud Plugin (`ObjectStore` resource, cluster `plugins` section, `Backup` with `method: plugin`) writing to Garage (R19), rather than the in-tree `spec.backup.barmanObjectStore`. Add cert-manager to `gitops/platform/`, because the plugin needs it.
- **Rationale**: in-tree Barman Cloud support has been deprecated since CloudNativePG 1.26 and is scheduled for removal ([migration guide](https://cloudnative-pg.io/plugin-barman-cloud/docs/migration/)). The removal version has moved several times, and recent release notes point to 1.31. Starting on the plugin avoids a forced migration mid-program.
- **Cost**: about 0.15 GB for cert-manager and the plugin. The memory budget in the plan is updated.
- **Session end**: no backup is created at the end of a session, because creating a `Backup` from `make down` would be a cluster write outside Argo CD (Principle I). Instead, see R14.
- **Restore**: the rebuild drill restores with a `bootstrap.recovery` cluster that references the same `ObjectStore`, replaying archived WAL to the latest point available.

## R11. Change events (FR-021)

- **Decision**: Argo CD Notifications with an `on-deployed` trigger posts a Grafana annotation (tags: `service`, `version`, `env`) through Grafana's HTTP API, and writes the same fields as a JSON log line that Loki stores.
- **Rationale**: annotations show releases on every dashboard, and the Loki record is queryable by the Project 2 correlation work. This writes only to the observability stack, not to cluster state, so Principle VIII still holds.
- **Alternatives considered**: a custom controller watching Argo CD Applications (more code); Git commit history alone (records when a change merged, not when it reached the cluster).

## R12. Traffic generator

- **Decision**: Locust in headless mode as a Deployment in each namespace, with a `LoadTestShape` that follows a daily-shaped curve. Peak rate, base rate and cycle length (default 2 hours) are set through environment variables in the GitOps overlay. Users are seeded synthetic accounts in Keycloak; purchases follow R6.
- **Rationale**: Locust is already in the plan's dependencies, and a shape class gives the FR-022 curve without a separate scheduler. The rate is set in Git, so changing it follows Principle I.
- **Alternatives considered**: k6 (good for the one-off SC-002 and SC-003 tests, still used there, but its JavaScript scenarios would duplicate the Python seed code).

## R13. Service-to-service authentication

- **Decision**: user requests carry the user's Keycloak access token from the BFF to each service. Service-to-service calls with no user (Payments worker → Orders, Orders sweeper → Payments) use a Keycloak client-credentials token per service. Each service checks audience and expiry. The two Stripe webhook routes are the only routes without a JWT; they authenticate with the Stripe signature instead.
- **Rationale**: FR-003 asks that every request be authenticated. The webhook exception is unavoidable and still authenticated, just by a different method.

## R14. Backing up at session end without writing to the cluster

- **Decision**: continuous WAL archiving through the Barman Cloud Plugin, with `archive_timeout` set to 60 seconds in each `Cluster`, plus a daily `ScheduledBackup` with `immediate: true` for the base backup. All of these are declared in Git. `make down` writes nothing to the cluster; it only reads. It waits until each `Cluster` reports continuous archiving as working and its most recent archived WAL is no older than 2 × `archive_timeout`, waits one more `archive_timeout`, then stops the node.
- **Rationale**: Principle I forbids anyone changing cluster state outside a Git commit applied by Argo CD, and that includes creating a `Backup` from a Makefile. With continuous archiving the data is already in object storage when the session ends, so the session-end step becomes a read-only check that the archive is current. The recovery point is at most about one minute of writes, all of them synthetic.
- **Spike result (Ticket 1.6, 2026-11-05)**: with the Barman Cloud Plugin neither the `Cluster` nor the `ObjectStore` status records the last archived WAL time, and an idle database archives nothing (the lab's dev and prod databases went 21 hours without a WAL), so "last archive no older than 120 seconds" would block `make down` indefinitely. `make down` instead reads each instance's metrics on port 9187 through the API server (read-only): `cnpg_collector_pg_wal_archive_status{value="ready"}` must be 0 and `cnpg_pg_stat_archiver_last_failed_time` must not be newer than `last_archived_time`, checked before and after one `archive_timeout`. The recovery point is unchanged: about one minute of writes.
- **Reading of FR-023**: "backed up when a session ends" is met by archiving that is current when the session ends, rather than by a separate backup job. The restore demonstration in the drill is unchanged.
- **Spike (Sprint 1, during T021)**: confirm where the plugin reports the last archived WAL time (the `Cluster` condition `ContinuousArchiving` and the `ObjectStore` status are the candidates), and that `archive_timeout` can be set in `spec.postgresql.parameters`. Write the field names into T013.
- **Alternatives considered**: commit a timestamped `Backup` manifest to the GitOps repo from `make down` (meets Principle I, but every session would need a pull request to a protected branch); record a session-end `Backup` as an exception to Principle I (keeps the simplest script, but makes the first exception to the rule the whole program depends on); hourly `ScheduledBackup` only (loses up to an hour of data).

## R15. CI hosts and how they are reached

- **Decision**:
  - **Jenkins controller** on the workstation, installed with Homebrew `jenkins-lts` and bound to `127.0.0.1:8080`. It runs as the workstation's dedicated standard (non-admin) account, not as the workstation's everyday account, through a system LaunchDaemon (`/Library/LaunchDaemons/com.sortedvintage.jenkins.plist`, `UserName` set to that account). It does not start at boot and is started and stopped with `sudo launchctl` with the lab session. `JENKINS_HOME`, its credentials store and the agent key all live in that account's home folder, with owner-only permissions. Its configuration (plugins, the lab host agent, jobs) is code in `infra/jenkins/` (Configuration as Code).
  - **The lab runs as the lab host's `bot` account** (ADR-0008). On the lab host, the standard (non-admin) account `bot` owns the whole lab: Docker Desktop with its 12 GB, the Kind cluster, the `sorted-vintage-infra` clone and `secrets.auto.tfvars`. `bot` stays logged in at the lab host's screen during a session, because Docker Desktop runs only inside a desktop session. The lab host's admin account is used only for Homebrew installs and system settings. From the workstation, `ssh lab` logs in as `bot` and `ssh lab-admin` as the admin. Docker commands use `bot`'s own context (`desktop-linux`), never `/var/run/docker.sock`, which points at whichever account ran Docker Desktop first.
  - **Naming**: the workstation's Jenkins account and the lab host's admin account are separate accounts on separate machines, and Jenkins never logs in to the lab host's admin account. Their names are kept out of the repository (ADR-0009).
  - **Lab host agent**: the controller starts it over SSH with a dedicated key (`/Users/<jenkins-account>/.ssh/sv_jenkins_agent` on the workstation), logging in as the lab host's `bot`. On the lab host the key is `restrict`ed: commands only, no forwarding and no pty. There is no inbound agent port (50000). GitHub cannot reach Jenkins, so jobs poll Git every 5 minutes.
  - **What Jenkins builds**: one pipeline job, `infra-terraform`, on the `main` branch of `sorted-vintage-infra` only. No multibranch job, no pull request or fork discovery: these are public repositories, so code from anyone else's branch never runs on the lab.
  - **Code quality**: SonarQube Cloud's free plan, CI-based analysis from the app repository's GitHub Actions, one SonarQube Cloud project per service in the monorepo, and the quality gate reported on each pull request by the SonarQube Cloud GitHub App.
  - **The third machine leaves the lab.** The platform runs on two machines: the lab host (cluster and build agent) and the workstation (workstation and Jenkins controller).
- **Rationale**: the workstation is on whenever a lab session runs, because sessions are driven from it, so Jenkins is available exactly when there is a cluster to change. Binding to loopback means nothing listens on the local network (Principle VI) without a tunnel or a firewall change. The controller with zero executors needs about 0.5–1 GB, which fits next to the workstation's other work, and stopping it between sessions frees that memory. SonarQube Cloud is free for public repositories, adds pull request decoration, and needs no machine.
- **Cost**: $0.
- **Trade-offs accepted**: the workstation is a personal laptop, so it now holds the agent key and the Jenkins credentials store; neither gives access to the cluster, whose credentials stay on the lab host. Running Jenkins as the workstation's Jenkins account keeps a large, plugin-based server out of the everyday account: it cannot read that account's SSH keys, `gh` login, keychain or files, provided the everyday home folder is not group-readable (`chmod 700`, a step in the runbook). The cost is a `sudo` prompt to start and stop Jenkins each session. On the lab host, builds and Terraform run as `bot`, so they never have admin rights or reach the admin's keys and `gh` login; the cost is that `bot` must be logged in at the lab host's screen for Docker Desktop to run. Memory is tighter when a local model runs at the same time; stop Jenkins first if needed.
- **Spike (Sprint 1, T105)**: confirm the SonarQube scan action runs on `ubuntu-24.04-arm`. If it does not, run only the scan job on `ubuntu-24.04`; analysis produces no image, so the arm64 rule for runtime images is unaffected.
- **Alternatives considered**: Jenkins on the third machine (needs a third machine on all session, and a reverse SSH tunnel plus firewall rules to stay closed to the local network; tried and dropped on 2026-10-30); Jenkins on the lab host (competes with the cluster for the 4 GB left outside Docker); a GitHub Actions self-hosted runner on the lab host instead of Jenkins (simpler, but removes the Jenkins-versus-Actions comparison the program plans to publish); self-hosted SonarQube (about 2 GB and a server to patch).
- **Constitution impact**: the Additional Constraints line "third machine 8 GB runs Jenkins and SonarQube only" no longer matches, and the workstation's line gains the Jenkins controller. Done as a MINOR amendment, 1.1.0 → 1.2.0, recorded in ADR-0008 (T106).

## R16. Keycloak's database

- **Decision**: Keycloak stores its data in its own CloudNativePG `Cluster`, `keycloak-db`, in the `keycloak` namespace: one instance, a `keycloak` database, continuous WAL archiving and a daily `ScheduledBackup` through the Barman Cloud Plugin, like the service databases (R10, R14). Its `ObjectStore` writes to the prod Garage's `backups` bucket under the prefix `keycloak/`. The restore mode committed in `gitops/platform/postgres/` (T076) selects `bootstrap.recovery` for `keycloak-db` as well, so the rebuild drill restores accounts with the orders that reference them. Realms are imported from JSON with the strategy `IGNORE_EXISTING`, so a restored database is never overwritten by the import.
- **Rationale**: without a persistent database Keycloak keeps users only for the life of its pod, so accounts would vanish on stop and start (FR-024) and on every rebuild, and every `buyer_sub`, `seller_sub` and `account_sub` in the service databases would point at nobody. FR-023 asks for the data stores to be backed up and restored; Keycloak's is one of them.
- **Cost**: about 0.25 GB for one more Postgres instance. The memory budget in the plan is updated.
- **Alternatives considered**: a `keycloak` database inside the `sv-prod` `Cluster` (no extra instance, but the shared identity store would live inside one environment's database and be restored with prod only); Keycloak's built-in dev storage on a persistent volume (not supported for production use, and outside the backup and restore path); an object store in the `keycloak` namespace (another 0.2 GB for one small archive).

## R17. Connected accounts on Accounts v2

- **Decision**: Payments creates each seller's connected account with Accounts v2 (`POST /v2/core/accounts`): `dashboard: none`, `identity.country: us`, `defaults.responsibilities` with `fees_collector: application` and `losses_collector: stripe`, and two configurations, `merchant` (card payments requested) and `recipient` (Stripe-balance transfers requested). Onboarding is Stripe-hosted through `POST /v2/core/account_links` with `use_case.type: account_onboarding`. A seller's payout status is `ready` when the merchant's `card_payments` and the recipient's `stripe_transfers` capabilities are both `active`. Payments stays on destination charges: a v1 PaymentIntent with `transfer_data.destination` set to the account and an `application_fee_amount`.
- **Events**: account and capability changes arrive as thin events (`v1.account.updated`, `v1.capability.updated`) through the second forwarder container (R4). A thin event carries only the event and the related object's ID, so Payments fetches the account from Stripe and applies it through the same code as the reconciliation loop (R5).
- **Rationale**: new sandboxes refuse Accounts v1 creation (`POST /v1/accounts` returns 400) and Stripe directs new Connect integrations to Accounts v2. Nothing that creates accounts is built yet, so changing now costs documentation only. The Express dashboard is not available: it needs the platform to collect losses, which this platform cannot do (`account_creation_losses_collector_unavailable`), and with Stripe as losses collector only `none` or `full` is accepted. `none` keeps the marketplace's own seller pages, Stripe-hosted onboarding and destination charges.
- **Cost**: $0 in test mode. The platform pays Stripe's fees on connected accounts (`fees_collector: application`), which matters only if the program ever goes live.
- **Trade-offs accepted**: sellers get no Stripe dashboard; the marketplace shows payout status itself. Each thin event costs one API call to fetch the account. Payments handles two event shapes, v1 snapshots for payments and thin events for accounts.
- **Alternatives considered**: enabling "Accounts v1 support" in each sandbox's Dashboard (keeps the original design, but builds on a path Stripe tells new integrations to avoid); the platform as losses collector, which allows the Express dashboard (needs the platform to take on liability for sellers' losses, a risk setting not wanted for a lab); `dashboard: full` (the seller owns the whole Stripe relationship, a poorer fit for a marketplace that sets the fee and routes the funds).
- **Evidence**: [spikes.md, T009](../../sprints/sprint-1/spikes.md#t009-stripe-signing-secrets-research-r3-r4).

## R18. Ingress controller: Traefik

- **Decision**: Traefik, installed by Argo CD from its Helm chart in namespace `traefik`, as a single replica pinned to the Kind node with `hostPort` 80 and 443, so Kind's loopback port mappings (R2) reach it. The mkcert `*.sortedvtg.lan` certificate (T012) is its default TLS certificate, through a `TLSStore` named `default`. Routes are standard Kubernetes `Ingress` objects with `ingressClassName: traefik`, so the services stay portable to Gateway API later.
- **Rationale**: the plan used ingress-nginx, which the Kubernetes project retired in March 2026: no more releases, bug fixes or security patches ([Ingress NGINX retirement](https://kubernetes.io/blog/2025/11/11/ingress-nginx-retirement/)). A front door with no security fixes contradicts Principle VI. Traefik is maintained, needs about 0.1 GB, serves both `Ingress` and Gateway API, and binds to the node's ports with `hostPort` without extra configuration.
- **Cost**: $0; about 0.1 GB, within the plan's ingress row.
- **Alternatives considered**: keeping ingress-nginx (works, but unpatched); Envoy Gateway (Gateway API native, but it creates its proxies dynamically, so pinning them to the Kind node's ports takes extra configuration, and it uses more memory).

## R19. Object storage: Garage

- **Decision**: Garage, an S3-compatible object store, one single-node instance per environment namespace (`sv-dev`, `sv-prod`) with `replication_factor = 1`. Its metadata and data live on the Kind `extraMounts` path `/var/lab-data/garage-<env>`, outside the cluster lifecycle, so photos and backups survive the rebuild drill. Each instance has buckets `photos` and `backups`. Keycloak's database backs up to the prod instance's `backups` bucket under `keycloak/` (R16).
- **Configuration**: Garage's layout, buckets and keys are set through its CLI, not by its Helm chart, so an idempotent Argo CD `PostSync` Job applies them. This is a recorded exception to Principle VIII, with its limits, in the plan's Complexity Tracking. The S3 access keys, the RPC secret and the admin token come from Secrets that Terraform creates from `secrets.auto.tfvars` (T012); the Job imports the keys with `garage key import`, so a rebuilt instance gets the same keys and nothing is generated inside the cluster.
- **Rationale**: the plan used MinIO, whose community edition went into maintenance mode in December 2025 after it stopped publishing images and binaries in October 2025, and whose repository was later archived ([MinIO CE in 2026](https://glukhov.org/data-infrastructure/object-storage/minio-dead/)). Garage is maintained, ships as a single binary built for self-hosting, and uses little memory.
- **Cost**: $0; about 0.1 GB per instance, less than the MinIO estimate in the plan.
- **Spike (Sprint 1, T022)**: confirm a CloudNativePG base backup and WAL archive through the Barman Cloud Plugin land in Garage, and that a `bootstrap.recovery` cluster restores from them. If the plugin needs an S3 feature Garage lacks, use SeaweedFS instead.
- **Alternatives considered**: SeaweedFS (mature S3 API, but several components and more memory); the community fork `pgsty/minio` (keeps MinIO alive, but it is a small independent fork whose name may change); MinIO from source (unmaintained upstream).

## R20. Policy engine API: Kyverno ValidatingPolicy

- **Decision**: Kyverno 1.19.2 (chart 3.9.2) with the policies written as `policies.kyverno.io/v1` `ValidatingPolicy` (CEL), not `kyverno.io/v1` `ClusterPolicy`. Kyverno generates the matching checks for Deployments, StatefulSets, DaemonSets, ReplicaSets, Jobs and CronJobs from each pod rule. The same files run at admission (Argo CD app `kyverno-policies`) and in the GitOps `checks` workflow (`kyverno test` and `kyverno apply`).
- **Rationale**: Kyverno 1.19 deprecates the legacy `kyverno.io` policy types and returns an admission warning for each; 1.20 (in release candidate in November 2026) removes them ([kyverno#16868](https://github.com/kyverno/kyverno/pull/16868)). Writing `ClusterPolicy` now would mean a rewrite at the next upgrade.
- **Exclusions**: platform namespaces by `namespaceSelector`; the data stores inside `sv-dev` and `sv-prod` by label, each bound to its own upstream image, so the label alone lets no other image in. Every exclusion is listed with its reason in the policy file. Rules are never turned to audit mode.
- **Cost**: $0. Admission and background controllers only (cleanup and reports controllers off, background scans off), within the plan's 0.4 GB.
- **Alternatives considered**: `ClusterPolicy` (deprecated, see above); native `ValidatingAdmissionPolicy` alone (no CLI test harness for the CI half of FR-027).

## R21. Listings framework version: Spring Boot 4

- **Decision**: Spring Boot 4 (4.1.x, the Spring Initializr default in November 2026) on Java 21 and Gradle for the Listings service (T035), not Spring Boot 3 as first planned. Decided by Richard on 2026-11-06.
- **Rationale**: Spring Boot 3's open-source support has ended, so a new service on it would start out of support. The Sprint 2 JVM spike was already built on Boot 4.1.2 with the OpenTelemetry Java agent 2.33.1 and fitted the plan's memory budget (241 MiB after load under a 512 Mi limit), so nothing measured changes.
- **What it means for T035**: Spring Framework 7 and Jakarta EE 11; Jackson 3 is the default JSON library; Boot 4 splits starters into smaller modules, so the web starter is `spring-boot-starter-webmvc`. Write the service against Boot 4 from the start; do not copy Boot 3 examples unchanged.
- **Cost**: $0.
- **Alternatives considered**: Spring Boot 3.5 (support ended; would need an upgrade within the project's life).

## R22. SLO window for a lab that runs in sessions

- **Decision**: Service level objectives (T123, `docs/slo.md`) are request-based ratios over a **rolling 7-day window**, measured at the BFF, per environment. Decided 2026-12-02.
- **Rationale**: The lab is not always on: it is stopped between sessions and, until 2026-12-02, its host slept after a minute idle (393 sleep and wake cycles in one night). A time-based objective ("up 99.9% of minutes") would count every stopped hour as down, or would need the gaps excluded by hand. A ratio of requests counts only what users (here, the traffic generator) actually asked for, so hours with the lab off neither spend nor earn budget. Seven days is the longest window Prometheus keeps (7-day retention), and long enough to hold several sessions.
- **What it means**: an outage while nobody is sending traffic is invisible to the SLO, which is accepted for a lab; the traffic generator gives a steady denominator while it runs. Burn-rate alerts (deferred) use shorter windows over the same ratios.
- **Cost**: $0.
- **Alternatives considered**: time-based availability (penalises the lab being off); 28- or 30-day windows (longer than Prometheus keeps); per-service SLOs instead of journeys (more numbers, and a user cares about the journey).

---

## Plan changes from this research

| Research | Change to plan.md |
| --- | --- |
| R1 | Kind cluster is one node; memory row updated |
| R2 | Ingress binds to loopback until Tailscale; Principle VI deviation tracked |
| R3 | One Stripe sandbox per environment |
| R5, R8 | Reconciliation loop, inbox and outbox added to key design decisions |
| R10 | Barman Cloud Plugin and cert-manager; memory row updated |
| R14 | `make down` only checks that WAL archiving is current; it creates no `Backup` |
| R15 | Jenkins controller on the workstation, as its own standard account, bound to loopback, building `main` only; the lab and the agent run as the lab host's standard account `bot`; SonarQube Cloud for code quality; the third machine leaves the lab |
| R4, R17 | Payments row: connected accounts on Accounts v2 with Stripe-hosted onboarding; webhooks row: the forwarder runs a snapshot and a thin-event `stripe listen` |
| R18 | Ingress is Traefik in namespace `traefik`; ingress-nginx is retired |
| R19 | Object storage is Garage per environment on `/var/lab-data/garage-<env>`; MinIO's community edition is archived |
| R20 | Kyverno policies are `ValidatingPolicy` (CEL); the legacy `ClusterPolicy` type is removed in Kyverno 1.20 |
| R16 | Keycloak's database is its own CloudNativePG `Cluster` in the `keycloak` namespace, archived to the prod Garage and restored in the drill; memory row updated |
| R21 | Listings is Spring Boot 4 on Java 21, not Spring Boot 3 |
| R22 | SLOs are request ratios over a rolling 7-day window at the BFF (`docs/slo.md`) |

## Tasks

These decisions are applied in [tasks.md](./tasks.md): the spikes are T008, T009 and T052; the Kind module is T010; the per-environment Stripe and certificate Secrets are T012; cert-manager, the Barman Cloud Plugin and WAL archiving are T017 and T021; the read-only session-end check is T013; reconciliation is T045 and T069; the Orders outbox relay is T065; the trace continuity check is T084; the Jenkins controller, its workstation setup, SonarQube Cloud and the constitution amendment are T103–T106; Keycloak's database is T021, T025 and T076; connected accounts on Accounts v2 are T042–T045, T049 and T066.
