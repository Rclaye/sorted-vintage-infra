# ADR-0003: Stripe Connect through the CLI forwarder, one sandbox per environment

- **Status:** Accepted
- **Date:** 2026-12-02 (decided 2026-10-29 in research R3, R4 and R5; written up for Gate 1)

## Context

Sorted Vintage is a marketplace: buyers pay, the platform keeps a fee, and sellers are paid out. That is Stripe Connect with destination charges, in test mode only (no real money). Stripe reports outcomes by webhook: a payment succeeded or failed, a seller's onboarding changed.

The lab has no inbound internet. Ingress listens on the lab host's loopback, no router port is open, and the lab is off between sessions (ADR-0001, research R2). Stripe cannot reach a webhook endpoint in it. The project also has dev and prod environments in one cluster (ADR-0004), and each must keep its own payments, sellers and events (FR-019).

## Decision

- **One Stripe sandbox per environment:** `sorted-vintage-dev` and `sorted-vintage-prod`, each with its own keys, Connect settings, sellers and events.
- **Webhooks arrive through the Stripe CLI, not a public endpoint.** A `stripe-forwarder` Deployment in each namespace runs `stripe listen` twice: platform events (`payment_intent.succeeded`, `payment_failed`, `canceled`) to Payments' `/webhooks/stripe`, and connected-account thin events to `/webhooks/stripe-connect`. The CLI connects outward to Stripe, so nothing listens on the internet. Its image is mirrored to our registry and pinned by digest. Its signing secret is redacted from its own output.
- **Payments verifies every event's signature and applies each one once** (an inbox keyed by event ID), so a resent or duplicated event changes nothing.
- **Reconciliation covers what the forwarder misses.** At startup and every 5 minutes, Payments reads any PaymentIntent still open after 2 minutes from Stripe and applies its outcome through the same idempotent path. Since 2026-12-02 it also cancels any still waiting for a buyer after 30 minutes (app #35).

## Consequences

- No public endpoint, tunnel service or open port, and $0.
- Events sent while the lab is off, or while the forwarder is down, are **not replayed** (`stripe listen` only forwards while connected). Reconciliation makes this a delay, not a loss. Measured in the AI explainer's incidents: a wrong signing secret delayed one order by 6 min 49 s, and a silent forwarder another by 6 min 33 s. Both were paid by reconciliation, with nothing lost.
- **A silent forwarder is invisible to health checks**: Payments stays healthy, and only the missing webhooks show it. The checkout dashboard plots webhooks by status for this reason, and the explainer reports "paid by reconciliation, no webhook delivered" as a fact.
- The signing secret changes when the sandbox's CLI session is re-created (as after the lab's move on 2026-11-30). Payments then refuses events until the Secret is updated from Terraform. How to spot and fix it is in `sprints/sprint-4/sessions.md` (the 2026-11-30 move).
- Dev and prod never see each other's sellers or payments. The Stripe connector used for debugging is scoped to the dev sandbox only.

## Alternatives considered

| Option | Why not |
| --- | --- |
| A public webhook endpoint (tunnel service, port forward, cloud function relay) | Opens the lab to the internet or adds a paid or third-party relay; breaks the loopback-only rule (research R2) |
| One shared test account with an environment tag in metadata | Payments could filter its own events, but connected accounts and their updates would be shared: a seller onboarded in dev would appear in prod (research R3) |
| Rely on Stripe's webhook retries | Retries go to registered endpoints, not to a CLI session that has stopped listening (research R5) |
| Hosted Stripe Checkout instead of PaymentIntents | The headless traffic generator cannot complete a hosted page; confirming a PaymentIntent with a test card exercises the same webhook path (research R5) |
