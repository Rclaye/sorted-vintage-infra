# Sorted Vintage

A peer-to-peer resale marketplace running on a Kubernetes platform that is built, changed and rebuilt only from Git. The marketplace is the workload; the platform is the project. Over six projects, the goal is a platform that detects, diagnoses and safely fixes its own incidents, with every AI claim scored against failures caused on purpose and labelled in advance.

**Status (Gate 1, December 2026):** Project 1 of 6 is done. Buyers and sellers can trade in dev, the platform rebuilds itself from Git, and one purchase can be followed through logs, a trace and a dashboard. The first AI feature, an **incident explainer**, runs on a local model and is scored in public, misses included. The case study is at **[rclaye.github.io/sorted-vintage.html](https://rclaye.github.io/sorted-vintage.html)**, part of my [DevOps portfolio](https://rclaye.github.io/).

| Repo | Role |
| --- | --- |
| **sorted-vintage-infra** (this one) | Terraform, the Jenkins pipeline, ADRs, runbooks, specs, sprint plans and the verification log |
| [sorted-vintage-app](https://github.com/Rclaye/sorted-vintage-app) | Service code, the AI incident explainer (`tools/explainer`) and the GitHub Actions build pipeline |
| [sorted-vintage-gitops](https://github.com/Rclaye/sorted-vintage-gitops) | Desired state that Argo CD applies to the cluster, the dashboards and the Kyverno policies |

## The lab

Two machines on a desk, $0 a month ([ADR-0001](docs/adr/0001-local-kind-instead-of-eks.md)). Nothing in the lab is reachable from the internet.

```mermaid
flowchart LR
  subgraph ws[Workstation]
    browser[Browser]
    jenkins[Jenkins controller]
    explainer[AI incident explainer<br/>+ local model in Ollama]
  end
  subgraph lab[Lab host: one Kind node]
    argo[Argo CD]
    subgraph dev[sv-dev]
      svcs[BFF, Listings, Orders,<br/>Payments, Notifications]
      data[(Postgres, RabbitMQ,<br/>Garage)]
      traffic[Traffic generator]
      fwd[Stripe forwarder]
    end
    prod[sv-prod<br/>same layout]
    obs[Prometheus, Grafana,<br/>Loki, Tempo, Alloy]
  end
  gh[GitHub: three repos,<br/>Actions, container registry]
  stripe[Stripe test sandboxes]
  browser -->|SSH tunnel, loopback only| lab
  explainer -->|SSH tunnel, reads only| obs
  jenkins -->|SSH agent| lab
  argo -->|pulls| gh
  fwd -->|outbound only| stripe
  traffic --> svcs
```

## How a change reaches production

```mermaid
flowchart LR
  dev[Engineer] -->|pull request| app[app repo]
  app --> ci[GitHub Actions<br/>test, SonarQube Cloud,<br/>Trivy, push to GHCR]
  ci -->|GitHub App opens a PR<br/>with the new dev tag| gitops[gitops repo]
  gitops -->|policy check, auto-merge| argo[Argo CD]
  gitops -->|promotion PR,<br/>human approval| argo
  argo --> devns[sv-dev]
  argo --> prodns[sv-prod]
  dev -->|pull request| infra[infra repo]
  infra --> jenkins[Jenkins<br/>plan, approval, apply, verify]
  jenkins --> cluster[Kind cluster<br/>and Argo CD bootstrap]
```

No pipeline holds cluster credentials. CI can only write to Git, Argo CD is the only thing that writes to the cluster, and a rollback is a `git revert` ([ADR-0002](docs/adr/0002-git-is-the-only-path-to-the-cluster.md)). Every Jenkins build ends by running the current sprint's verify script ([`verify_sprint4.sh`](sprints/sprint-4/verify_sprint4.sh)).

## The AI incident explainer

Give it an order ID and it says what went wrong with that order and whether it recovered, citing a log line, trace or deploy event for every claim. "Not enough evidence" is an allowed answer.

- **Local and read-only:** a 4-billion-parameter model (`qwen3.5:4b`) in Ollama on the workstation. It uses no hosted API and no tools, and has only read access to Loki and Tempo. Secrets and emails are removed before the prompt, which is tested with one planted value of each kind.
- **Scored honestly:** five incidents caused on purpose in dev (a declined card, Payments down, Notifications down, a silent Stripe forwarder, a bad deploy), with each expected cause written down before the incident was caused.

| Design | Right | Partly right | Wrong | Time per answer |
| --- | --- | --- | --- | --- |
| v1 | 0 | 4 | 1 | 12–36 s |
| Round 2 (generic evidence fixes, same labels) | 2 | 3 | 0 | 12–24 s |

The first round's misses were missing evidence, not a weak model: the collector dropped the fields that said "declined", "reconciliation" and which app a deploy changed. Round 2 fixed that and revealed a new failure: the model blamed any deploy, but Argo CD restoring a service looks exactly like a real change. The [scorecard](sprints/sprint-4/evidence.md#t126-ai-incident-explainer-scorecard-2026-12-01-and-2026-12-02) has every run, the model comparison (a 9B model did worse than the 4B) and the [known limitations](sprints/sprint-4/evidence.md#whats-still-wrong-known-limitations). The code is in [`tools/explainer`](https://github.com/Rclaye/sorted-vintage-app/tree/main/tools/explainer).

## Measured

Every number links to its row in the [verification log](docs/verification-log.md): how it was run, the result, the date and the evidence. Open and partial checks are listed there too.

| What | Result | Target | Evidence |
| --- | --- | --- | --- |
| Empty lab host to a working purchase, from Git (SC-004) | **24 min 2 s**, all data restored (Partial: two hand steps, both fixed since; a clean drill is still open) | 30 min | [Ticket 4.1](docs/verification-log.md#ticket-41-rebuild-from-git-t076t079-t110) |
| Restart to healthy, with orders and dashboards kept (SC-008) | **74 s** | 10 min | [Ticket 4.1](docs/verification-log.md#ticket-41-rebuild-from-git-t076t079-t110) |
| Items sold twice under 1,000 simultaneous checkouts (SC-003) | **0** | 0 | [Ticket 3.8](docs/verification-log.md#ticket-38-verify-and-measure-t075-t058-t113-memory-checkpoint-1) |
| Checkout p95 at the traffic generator's rate (SC-002) | **0.64 s** | under 2 s | [verify_sprint4.sh run](docs/verification-log.md#ticket-44-follow-one-purchase-t084t087-t114-t123) |
| One purchase, one trace across all five services (SC-005) | **52–59 spans**, every service | every service | [Ticket 4.4](docs/verification-log.md#ticket-44-follow-one-purchase-t084t087-t114-t123) |
| One purchase found by its order ID in every service's logs | **5 of 5** services; 0 unredacted secrets in 7 days of logs | all | [Ticket 4.3](docs/verification-log.md#ticket-43-logs-t125) |
| Pods' memory, 95th percentile over 24 h with traffic and logging | **9.06 GiB** of an 11.9 GiB node | under 10 GiB | [Ticket 4.2](docs/verification-log.md#ticket-42-traffic-t088t091) |
| Policy at admission and in CI | **6 of 6** bad manifests rejected, 3 of 3 good accepted | all | [Ticket 1.4](docs/verification-log.md#ticket-14-policy-at-admission-and-in-ci) |
| A Deployment deleted by hand comes back (drift) | **0.6 s** | | [Ticket 1.3](docs/verification-log.md#ticket-13-platform-add-ons-by-argo-cd) |
| Service level objectives, 7 days | Browse met (99.99%). Checkout availability **missed** (budget spent by a token-expiry bug on Dec 1) | [slo.md](docs/slo.md#the-objectives) | [where they stand](docs/slo.md#where-they-stand-measured-2026-12-02-2240-utc-sv-dev) |

Found by these checks and fixed on the way: a clock jump expiring service tokens early, Listings running out of memory under a burst of checkouts, a slow Stripe call failing checkouts and leaving payments open, and the lab host sleeping after a minute idle.

## What is running

- **Platform, all from Git:** Argo CD (44 applications, all Synced and Healthy), Traefik, cert-manager, Kyverno, Keycloak with realms from Git, CloudNativePG Postgres with WAL archiving and backups ([ADR-0005](docs/adr/0005-cloudnativepg-with-barman-cloud-over-crossplane.md)), RabbitMQ, Garage (S3), Prometheus, Grafana, Alertmanager, Loki, Tempo, Alloy and an OpenTelemetry Collector.
- **Environments:** `sv-dev` and `sv-prod` as namespaces of one cluster, each with its own data stores and Stripe sandbox ([ADR-0004](docs/adr/0004-namespaces-not-clusters.md), [ADR-0003](docs/adr/0003-stripe-connect-through-the-cli-forwarder.md)).
- **Services:** BFF, Orders, Payments and Notifications (FastAPI) and Listings (Spring Boot), all current in dev; prod runs older versions until each promotion is approved. A Locust traffic generator browses and buys in dev all day.
- **Observing one purchase:** a Grafana dashboard of the checkout path with deploy markers and SLOs; logs link to traces and back.

## What's next

Project 1 closes with a retro and the deferred work (refusing unsigned images at admission, the template service, burn-rate alerts). Then, in order: **Project 2** correlates changes with incidents, **Project 3** detects anomalies from the traffic history, **Project 4** grows the explainer into an investigator, **Project 5** adds a remediation agent whose fixes go through the same policies and pull requests as people's, and **Project 6** is a self-service portal for developers. Each is scored the same way: labels first, misses published.

## How this was built

I planned it before I built it. A written spec set the goals and the numbers that define "working": checkout p95 under 2 seconds, zero double-sales across 1,000 concurrent attempts, and a full rebuild from an empty host in under 30 minutes. The architecture fixed the constraints (one 16 GB machine, $0 a month, no inbound internet) and the stack. Every open question went into a numbered research note before any code was written, and the service contracts were defined before the services.

The work ran in five sprints, each ending with a script that re-checks everything built so far. Choices with real trade-offs became [Architecture Decision Records (ADRs)](docs/adr/). Every check, how it was run and what happened, lives in a public [verification log](docs/verification-log.md), failures included.

## Where to look

1. [Constitution](.specify/memory/constitution.md): the eight rules every change follows.
2. ADRs: [0001](docs/adr/0001-local-kind-instead-of-eks.md) local Kind, [0002](docs/adr/0002-git-is-the-only-path-to-the-cluster.md) Git as the only path, [0003](docs/adr/0003-stripe-connect-through-the-cli-forwarder.md) Stripe through the CLI, [0004](docs/adr/0004-namespaces-not-clusters.md) namespaces, [0005](docs/adr/0005-cloudnativepg-with-barman-cloud-over-crossplane.md) CloudNativePG, [0006](docs/adr/0006-policy-in-ci-and-at-admission.md) policy in CI and at admission, failing closed, [0007](docs/adr/0007-single-node-kind-and-ssh-only-access.md) one node and SSH-only access, [0008](docs/adr/0008-jenkins-on-the-air-and-sonarqube-cloud.md) Jenkins and SonarQube Cloud, [0009](docs/adr/0009-machine-and-account-names-stay-out-of-git.md) names out of Git.
3. [Verification log](docs/verification-log.md), the [explainer's scorecard](sprints/sprint-4/evidence.md) and the [SLOs](docs/slo.md).
4. Retros and spike notes ([Sprint 1](sprints/sprint-1/sprint1_retro.md), [Sprint 3](sprints/sprint-3/sprint3_retro.md), [Sprint 4 spikes](sprints/sprint-4/spikes.md)): what went wrong and what changed because of it.
5. [Spec](specs/001-marketplace-local-cloud/spec.md), [plan](specs/001-marketplace-local-cloud/plan.md), [research](specs/001-marketplace-local-cloud/research.md) and [tasks](specs/001-marketplace-local-cloud/tasks.md) for Project 1.
6. The pipelines: [build.yml](https://github.com/Rclaye/sorted-vintage-app/blob/main/.github/workflows/build.yml) in the app repo, [promote.yml](https://github.com/Rclaye/sorted-vintage-gitops/blob/main/.github/workflows/promote.yml) and [prod-gate.yml](https://github.com/Rclaye/sorted-vintage-gitops/blob/main/.github/workflows/prod-gate.yml) in the gitops repo, and the [Jenkinsfile](jenkins/Jenkinsfile) here.

## Layout

```text
.specify/            Spec Kit: constitution (memory/), templates, scripts and workflows
specs/               Spec Kit features: spec, plan and tasks per project
sprints/sprint-N/    Sprint spec, verify script and retro
docs/adr/            Architecture decision records
docs/runbooks/       Operating procedures
scripts/             Lab setup and audit scripts
terraform/           Cluster and bootstrap roots (from Sprint 1)
```

## Set up a machine

```bash
brew bundle --file scripts/Brewfile
```

The [Brewfile](scripts/Brewfile) lists the toolchain. The remaining setup steps are in [Sprint 0](sprints/sprint-0/sprint0.md), Tickets 0.3 and 0.4.

The Spec Kit workspace was created with Specify CLI 1.2.5 (sh scripts; options in `.specify/init-options.json`). The CLI is only needed to upgrade it; the scripts run without it. Spec Kit records the active feature in `.specify/feature.json`, which is git-ignored, so on a fresh clone set it per shell:

```bash
export SPECIFY_FEATURE_DIRECTORY=specs/001-marketplace-local-cloud
```
