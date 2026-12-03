# Implementation Plan: Sorted Vintage Marketplace on the Local Cloud

**Branch**: `001-marketplace-local-cloud` | **Date**: 2026-10-29 | **Spec**: [spec.md](./spec.md)
**Input**: Feature specification from `specs/001-marketplace-local-cloud/spec.md`

## Summary

Build the version 1 marketplace (accounts, listings with photos, buy-now checkout with Stripe Connect in test mode, email notifications) as five services, and the local platform that runs it: a Kind cluster on the lab host built by Terraform, delivered by Argo CD from a GitOps repository, with images built by GitHub Actions on arm64 runners. Every service ships with metrics, logs and traces from day one, and a traffic generator keeps the platform busy so later projects have baselines to learn from.

## Technical Context

**Language/Version**: Python 3.12 (FastAPI services, BFF, traffic generator); Java 21 (Spring Boot 4 Listings service, research R21); HCL (Terraform 1.9+)
**Primary Dependencies**: FastAPI, SQLAlchemy 2, Jinja2 + HTMX (BFF pages), Spring Boot 4 (Web MVC, Data JPA), Stripe SDK, OpenTelemetry SDKs and auto-instrumentation, Keycloak (OIDC), RabbitMQ client (aio-pika), Locust (traffic)
**Storage**: PostgreSQL via the CloudNativePG operator, one cluster per environment with a database per service, plus one cluster for Keycloak (research R16), backups to Garage; Garage for photos (S3 API, research R19); RabbitMQ for events
**Testing**: pytest + httpx, JUnit 5 + Testcontainers, contract tests on service APIs, k6 or Locust for SC-002 and SC-003, `verify_sprintN.sh` per sprint
**Target Platform**: single-node Kind on Docker Desktop on one 16 GB arm64 host, linux/arm64 images; ingress bound to the lab host's loopback and reached over an SSH tunnel from the workstation until Tailscale is installed (research R1, R2)
**Project Type**: Web application, multi-service, across three repositories
**Performance Goals**: p95 checkout under 2 s at the baseline traffic rate (SC-002); zero double-sales across 1,000 concurrent attempts (SC-003)
**Constraints**: the lab runs in working sessions, so state must survive stop and start; at most 12 GB for all containers on the lab host; $0 recurring cost; no inbound internet access to the lab (Stripe webhooks arrive through the Stripe CLI forwarder)
**Scale/Scope**: about 50 synthetic users, 500 listings, a few requests per second, 2 environments, 5 services

### Key design decisions

| Decision | Choice | Why |
| --- | --- | --- |
| Service split | BFF (pages + session), Listings, Orders, Payments, Notifications | Gives a synchronous checkout chain and an asynchronous event path (Constitution VII) |
| Frontend | Server-rendered Jinja + HTMX in the BFF | Clarification 2026-10-29; no separate frontend build |
| Auth | Keycloak, one instance, one realm per environment; BFF does the OIDC code flow and holds the session; services validate JWTs | One identity system, separate users per environment, and real token-expiry failures |
| Payments | Stripe Connect with Accounts v2 (`dashboard: none`, Stripe as losses collector), destination charges with an application fee; Stripe-hosted onboarding through Account Links (research R17); PaymentIntents with the Payment Element | Clarification 2026-10-29; the traffic generator can confirm PaymentIntents without a browser (research R6) |
| Stripe accounts | One test-mode sandbox per environment | Each `stripe listen` receives every event on its account, so a shared account would cross dev and prod (research R3) |
| Webhooks into the lab | A forwarder Deployment in each namespace with two `stripe listen` containers: platform snapshot events and connected-account thin events, one signing secret | The lab has no public ingress (Constitution VI); research R4 |
| Missed events | Payments reconciles pending orders and onboarding status against Stripe at startup and every 5 minutes | Events sent while the lab is off are never forwarded (research R5) |
| Double-sell protection | Conditional update `available → reserved` in Listings, with a reservation row and 10-minute expiry sweeper | Single source of truth for item state (FR-009) |
| Idempotency | Payments stores each Stripe event once (inbox, unique on event ID) and applies it with retries; Orders validates state transitions and publishes through an outbox | FR-011; no lost events or dual writes when a service restarts mid-checkout (research R8) |
| Search | Postgres full-text search in Listings | Avoids a search engine on a 16 GB host |
| Events | RabbitMQ topic exchange `orders`; quorum queue per consumer; dead-letter queue after 5 attempts | FR-016, FR-017 |
| Environment generation | Argo CD ApplicationSet with a Git directory generator over `services/*/overlays/*` | FR-025; adding a folder adds an environment |
| Databases | CloudNativePG `Cluster` per namespace, and `keycloak-db` in the `keycloak` namespace (research R16); scheduled and on-demand backups to Garage through the Barman Cloud Plugin (needs cert-manager) | Constitution VIII; declarative backups replace scripts; the in-tree backup support is deprecated (research R10); chosen over Crossplane ([ADR-0005](../../docs/adr/0005-cloudnativepg-with-barman-cloud-over-crossplane.md)) |
| Backup durability | Garage's data is on a Kind `extraMount` on the lab host's disk, outside the cluster lifecycle | Backups survive the rebuild drill |
| Policy | Kyverno in the cluster (enforce) and `kyverno apply` in the GitOps repo's CI on every PR, same policy files | Constitution III; FR-027 |
| Service template | Copier template in `app/templates/service-fastapi` with OTel, health, metrics, Dockerfile, kustomize base | FR-026 |
| Environments | `sv-dev` and `sv-prod` namespaces; shared platform add-ons in their own namespaces | Clarification 2026-10-29 |
| Sessions | `make up` starts the Kind node container and waits for Argo CD health; `make down` checks, read-only, that each database's WAL archive is current, then stops the node. Continuous WAL archiving (`archive_timeout` 60 s) and a daily `ScheduledBackup` are declared in Git, so nothing is written to the cluster at session end (research R14). Data and telemetry live on persistent volumes | Clarification 2026-10-29; FR-024 |
| Images | GitHub Actions on `ubuntu-24.04-arm`, Trivy, push to GHCR, tag commit to GitOps repo | Constitution I; no local machine in the image build path |
| Infra pipeline | Jenkins controller on the workstation, as its own standard account, bound to loopback, building `main` only; agent on the lab host launched over SSH; jobs poll Git; plan → approval → apply, then the current sprint's `verify_sprintN.sh` as the final stage | Constitution III and VI and the sprint workflow; no port open on the local network, and no third machine (research R15, ADR-0008) |
| Code quality | SonarQube Cloud free plan, CI-based analysis per service from GitHub Actions, quality gate on each pull request | Free for public repositories; no server to run (research R15) |

### Memory budget (estimate, to be measured in Sprint 1)

| Component | Estimate |
| --- | --- |
| Kind, one node (system pods) | 0.9 GB |
| Argo CD | 0.6 GB |
| Prometheus, Grafana, Alertmanager, node exporter | 1.5 GB |
| Loki and Tempo (single-binary mode) | 0.8 GB |
| Keycloak | 0.7 GB |
| Postgres x3 (CloudNativePG: dev, prod, Keycloak) and its operator, RabbitMQ x2, Garage x2 | 1.95 GB |
| Kyverno (admission and background controllers) | 0.4 GB |
| cert-manager and the Barman Cloud Plugin | 0.15 GB |
| Services x2 environments (Listings JVM 0.4 GB, others 0.15 GB) | 2.0 GB |
| Ingress, Stripe forwarders, traffic generator | 0.4 GB |
| **Total** | **about 9.5 GB of 12 GB** |

If the measured total exceeds 11 GB, dev services scale to zero when not in use before anything else is cut.

**Measured and projected (2026-11-12, decided with Richard).** Pods measured 6.16 GiB at the end of Sprint 1 and 8.29 GiB at the end of Sprint 2 (node container 9.28 of 11.91 GiB; [sprint2_retro.md](../../sprints/sprint-2/sprint2_retro.md#memory-measured-again-t119)). What is left for Project 1, sized from the measured services: Orders and Notifications in two environments about +0.35 GiB, the Locust generator (T088, dev only, during sessions) +0.15 to 0.25, Loki, Tempo and Prometheus under steady traffic +0.3 to 0.5, Argo CD notifications (T086, T114) about +0.05, and the log shipper (T125) +0.2 to 0.4. That puts pods near 9.2 to 9.5 GiB median and 10 GiB at the 95th percentile: under the 11 GB line, but with the node container near 10.5 of 11.9 GiB, where the overlap during restarts matters.

- **When to measure:** after Orders and Notifications land, after the traffic generator, and after the log shipper; each time as T032 and T119 did.
- **Trigger:** pods' 95th percentile over 10 GiB at any of those points.
- **Levers, in this order, before scaling dev to zero:** a fixed heap for Listings in prod (it is half of all service memory; about 100 to 150 MiB per environment), prod BFF at 1 replica instead of 2 (about 50 MiB), shorter Loki, Tempo and Prometheus retention, then Docker Desktop at 13 GB instead of 12 (the lab host had 55% free with the lab up; a change to this plan's constraint, so Richard decides it at the time, and Ollama stays off during sessions).

## Constitution Check

*GATE: must pass before research; re-checked after design.*

| Principle | Status | How the plan meets it |
| --- | --- | --- |
| I. Git is the only path | Pass with deviation | GitHub Actions holds no cluster credentials; Argo CD syncs every workload from `sorted-vintage-gitops`; prod via PR. The Jenkins agent on the lab host holds the kubeconfig for cluster lifecycle and read-only checks only; see Complexity Tracking |
| II. Rebuildable from code | Pass | One command, `make rebuild`, applies `infra/terraform/cluster` then `infra/terraform/bootstrap` and waits for Argo CD (constitution 1.2.0, ADR-0008); seed job runs as an Argo CD PostSync hook; rebuild drill in Sprint 3 |
| III. Gate before change | Pass | Jenkins approval before apply; prod overlays change only by PR; Kyverno policies run in CI and at admission |
| IV. Ground truth | N/A | No AI claims in this feature; change events and traffic patterns are prepared for Project 2 |
| V. Observable by default | Pass | OTel SDK in every service, trace context propagated through RabbitMQ message headers, JSON logs with trace IDs |
| VI. Secure by default | Pass with deviation | Stripe test keys in Kubernetes Secrets created by Terraform from a local, git-ignored file; Trivy gate; non-root containers. Jenkins listens on the workstation's loopback only and runs as a dedicated standard account, not the everyday one (research R15). Tailscale is deferred (Sprint 0 retro), so the lab is reached by key-only SSH on the local network with ingress bound to loopback; see Complexity Tracking |
| VIII. Declarative infrastructure | Pass with deviation | Terraform creates the cluster, Argo CD, and the bootstrap Secrets with their namespaces, which the VI row describes; see Complexity Tracking. Databases and backups are CloudNativePG resources reconciled by Argo CD. Garage's buckets and keys are set by an idempotent `PostSync` Job declared in Git, because Garage has no declarative API; see Complexity Tracking |
| VII. Modest app | Pass | No offers, shipping, messaging or ratings; Postgres search instead of a search engine |

### Post-design re-check (after research and Phase 1)

Re-run on 2026-10-29 against [research.md](./research.md), [data-model.md](./data-model.md) and [contracts/](./contracts/):

- **I, III, VIII**: still pass, I and VIII with the deviations in Complexity Tracking. Reconciliation, inbox and outbox change only application data; change events write only to Grafana and Loki; backups are continuous WAL archiving and `ScheduledBackup` resources declared in Git and reconciled by CloudNativePG; `make down` only reads their status (research R14).
- **II**: still passes, and gets simpler: a single Kind node survives stop and start without manual repair (research R1).
- **V**: passes, with one obligation the design adds: the outbox stores `traceparent` so the queued step stays in the checkout trace (research R9).
- **VI**: deviation unchanged (Tailscale deferred). Every service route needs a JWT except the two Stripe webhook routes, which need a Stripe signature (contracts/README.md).
- **VII**: passes. Nothing added beyond v1 scope; cert-manager is the only new platform component, and the backup plugin requires it.

**Jenkins exception:** the Jenkins agent on the lab host holds the cluster's kubeconfig. Through `infra-terraform` it creates, destroys and rebuilds the cluster, installs Argo CD and the bootstrap Secrets, runs the rebuild drill (destroy, apply, restore), and runs read-only checks: health waits and the sprint's `verify_sprintN.sh` (reads and server-side dry runs). It never writes a workload that Argo CD manages. The same `make up` and `make down` targets the operator runs on the lab host only start or stop the node container and read the cluster. Recorded in Complexity Tracking.

## Project Structure

### Documentation (this feature)

```text
specs/001-marketplace-local-cloud/
├── spec.md
├── plan.md              # this file
├── research.md          # Phase 0: Stripe Connect local webhooks, OTel over RabbitMQ, Kind on Docker Desktop networking
├── data-model.md        # Phase 1: entities, states and transitions
├── quickstart.md        # Phase 1: empty machine to first purchase
├── contracts/           # Phase 1: OpenAPI per service, AsyncAPI for the orders exchange
└── tasks.md             # Phase 2: /speckit.tasks output
```

### Source Code (three repositories)

```text
sorted-vintage-infra/
├── terraform/
│   ├── modules/{kind-cluster, argocd-bootstrap, secrets}/
│   ├── cluster/            # replaceable: Kind nodes, port mappings
│   └── bootstrap/          # Argo CD, root app, secrets from local file
├── jenkins/Jenkinsfile     # plan → approval → apply / destroy, rebuild drill
├── docs/{adr/, runbooks/}
├── .specify/ and specs/    # this Spec Kit workspace
└── sprints/sprint-N/

sorted-vintage-app/
├── services/
│   ├── bff/                # FastAPI + Jinja + HTMX, OIDC session
│   ├── listings/           # Spring Boot, S3 photos in Garage, Postgres FTS, reservations
│   ├── orders/             # FastAPI, checkout orchestration
│   ├── payments/           # FastAPI, Stripe Connect, webhooks, ledger
│   └── notifications/      # FastAPI worker, RabbitMQ consumer, SMTP to Mailpit
├── templates/service-fastapi/   # Copier template for new services
├── tools/{traffic, seed}/
├── docker-compose.yml      # local development on the workstation
└── .github/workflows/      # build, test, scan, publish, bump tag

sorted-vintage-gitops/
├── bootstrap/root-app.yaml
├── platform/{cert-manager, traefik, kube-prometheus-stack, loki, tempo, otel-collector, keycloak, rabbitmq, postgres, garage, mailpit}/
└── services/<name>/{base, overlays/dev, overlays/prod}/
```

**Structure Decision**: three repositories so that CI, desired state and infrastructure have separate owners and permissions (Constitution I and III).

## Complexity Tracking

| Deviation | Why needed | Simpler alternative rejected because |
| --- | --- | --- |
| Jenkins agent on the lab host holds cluster credentials (Principle I); widened 2026-10-30 | Something has to create, destroy and rebuild the cluster and install Argo CD and the bootstrap Secrets. `infra-terraform` does this on apply, destroy and the rebuild drill (destroy, apply, restore), and reads the cluster for health waits and the sprint's `verify_sprintN.sh`, which in that `MINI=local` stage uses only reads and server-side dry runs; checks that write app data (the Sprint 2 scripted publish, T115) run only from the workstation, never from the agent. `make up` and `make down` on the lab host start or stop the node container and only read the cluster | Hand-installing Argo CD violates Principle II; giving GitHub Actions the kubeconfig would put it on hosted runners. Limits: the `lab` agent on the lab host only, the `main` branch of `sorted-vintage-infra` only, every apply and destroy behind a manual approval, and no writes to anything Argo CD manages |
| Terraform creates the bootstrap Secrets and their namespaces `sv-dev`, `sv-prod`, `traefik`, `monitoring` and `keycloak` (Principle VIII); accepted 2026-10-30, Garage Secrets added 2026-11-01, Grafana's generated admin password and Keycloak's admin, database and client secrets added 2026-11-03, the Sprint 2 verify seller's password and the seed client's secret proposed 2026-11-05 (T115, T051) | The Stripe keys, webhook signing secrets, database passwords, the mkcert TLS certificate and each Garage instance's RPC secret, admin token and S3 keys (research R19) must exist before Argo CD syncs the apps that read them, and there is no secret store yet | Committing them to Git breaks Principle VI. Argo CD does not manage these Secrets, so Terraform and Argo CD never write the same object. Ends when a secret store reconciled by Argo CD (SOPS or Sealed Secrets) replaces them, a later follow-up |
| A Job applies Keycloak's realm settings from Git (Principles I and VIII); proposed 2026-11-05 with the Sprint 2 plan, T120 | Keycloak imports a realm file only once (research R16, T109), so later changes to clients, scopes or the user profile would otherwise be made by hand in the live realm, outside Git | keycloak-config-cli runs as an Argo CD `PostSync` hook in `gitops/platform/keycloak/`, applies only what the realm files declare, deletes nothing it does not manage, and is idempotent, so Git stays the record of the realm. Hand edits in the admin console are not allowed. Ends if Keycloak gains an operator that reconciles realms from Git, or the realm moves to one |
| A Job configures Garage's layout, buckets and keys (Principle VIII); accepted 2026-11-01 | Garage has no declarative bucket or key API and no operator: its layout, buckets and keys are set through its CLI ([research R19](./research.md#r19-object-storage-garage)) | The Job is declared in `gitops/platform/garage/`, runs as an Argo CD `PostSync` hook on every sync, and is idempotent: it applies the one-node layout if unset, creates only the buckets `photos` and `backups` if missing, and imports the S3 keys from the Terraform-created Secret with `garage key import`. It never deletes or renames anything, so Git stays the record of what exists. Ends if Garage gains a declarative API or an operator, or if object storage moves to a store that has one |
| Shared Keycloak for both environments | Saves about 0.7 GB | Separate realms keep users and data independent, which satisfies FR-019. Its database `keycloak-db` is shared too and is restored with both environments (research R16) |
| CloudNativePG instead of Crossplane for databases | Declarative Postgres with backups, about 0.1 GB | Crossplane adds a composition layer with no cloud API to call locally; it fits the Project 6 self-service layer instead |
| Stripe CLI forwarder in the cluster | Webhooks cannot reach a lab with no public ingress | A public tunnel would open the lab to the internet (Principle VI) |
| Lab reached over SSH on the local network instead of Tailscale (Principle VI); accepted 2026-10-29 | Tailscale was deferred in Sprint 0 after the client misbehaved | Waiting for Tailscale blocks Sprint 1. Exposure is limited by binding ingress to loopback and allowing key-only SSH; ends when the Sprint 0 Tailscale follow-up is done, or the constitution is amended by ADR |
| Single Kind node instead of one control plane and two workers; accepted 2026-10-29 | Multi-node Kind clusters can fail to restart when Docker reassigns node IPs, which breaks FR-024 | Repairing node IPs by script is a manual step (Principle II); revisit when a Failure Lab scenario needs node failure |
