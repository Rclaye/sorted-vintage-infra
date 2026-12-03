# ADR-0004: Environments are namespaces in one cluster, not separate clusters

- **Status:** Accepted
- **Date:** 2026-12-02 (practice since Sprint 1; written up for Gate 1)

## Context

The platform needs a dev and a prod environment, with changes promoted from one to the other through Git (ADR-0002), and prod changed only after approval. All of it runs on one 16 GB lab host, as a single-node Kind cluster (ADR-0001, research R1). The node container has about 11.9 GiB, and the pods use about 9 GiB at the 95th percentile with traffic and logging running (memory checkpoints 2 and 3, 2026-12-02). The trigger for cutting back is 10 GiB.

## Decision

- **One cluster, two application namespaces: `sv-dev` and `sv-prod`.** Each has its own copy of everything an environment owns:
  - databases (a CloudNativePG `Cluster`, ADR-0005);
  - a RabbitMQ topology and users;
  - Garage object storage;
  - a Keycloak realm;
  - a Stripe sandbox and forwarder (ADR-0003);
  - Secrets from Terraform;
  - hostnames.
- **Shared once, cluster-wide:** Argo CD, the operators (CloudNativePG, RabbitMQ, cert-manager), Kyverno, Traefik, Keycloak's server, and the observability stack in `monitoring`.
- **Each service has one gitops base and two overlays** (`overlays/dev`, `overlays/prod`). An ApplicationSet makes one Argo CD Application per service and environment. Images reach dev automatically; prod only through a promotion PR that waits for the `prod-gate` approval.

## Consequences

- Much less memory than two clusters. The platform layer (Kubernetes itself, Argo CD, operators, Keycloak and observability) runs once: everything outside `sv-dev` and `sv-prod` used about 6.8 GiB on 2026-12-02, against 2.2 GiB for both environments together.
- Promotion is a Git change between two folders, and drift in either namespace is visible in one Argo CD.
- **Isolation is by convention and policy, not by machine.** A cluster-wide failure takes both environments down together: the node pausing while the lab host slept, or an operator bug. So does pausing Argo CD's controller, as the explainer's incident drills did.
- **Noisy neighbours share one node's CPU and memory.** A dev load test (1,000 simultaneous checkouts) shares the node with prod. It OOMKilled dev's Listings once (2026-12-02), and prod was unaffected only because each pod has its own memory limit. Resource requests and limits on every container are a Kyverno policy for this reason.
- Telemetry carries `namespace` everywhere, so dashboards, SLOs and the explainer pick an environment with one label.

## Alternatives considered

| Option | Why not |
| --- | --- |
| Two Kind clusters on the lab host | Runs most of the platform layer twice (several GiB more): well over the node's 11.9 GiB with traffic and logging running |
| A second cluster on another machine | The third machine left the lab (ADR-0008); the workstation runs Jenkins and the local model instead |
| vcluster or similar virtual clusters | Better API isolation, but another control plane per environment and more memory, for a two-environment lab with one operator |
| Prod only in the cloud | Breaks the $0 budget and the rebuild-from-Git drill (ADR-0001) |
