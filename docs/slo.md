# Service level objectives

What "working" means for Sorted Vintage, in numbers: two user journeys, an availability and a latency objective for each, and how much failure they allow. Task T123, Ticket 4.4; the window's reasoning is research [R22](../specs/001-marketplace-local-cloud/research.md#r22-slo-window-for-a-lab-that-runs-in-sessions).

## The objectives

All four are measured **at the BFF**, the edge the browser talks to. A failure or slow answer in Listings, Orders, Payments or Stripe shows up there as a 5xx or a slow response, so the edge covers the services behind it. Each is a ratio of requests, over a **rolling 7-day window**, per environment (`sv-dev` measured; `sv-prod` once its services are promoted).

| Journey | SLI | Good request | Objective | Error budget (7 days) |
| --- | --- | --- | --- | --- |
| Browse (BFF, Listings) | Availability | `GET /`, `/search`, `/items/{listing_id}` answered without a 5xx | **99.9%** | 0.1% of browse requests |
| Browse | Latency | the same requests answered within **250 ms** | **99%** | 1% |
| Checkout (BFF, Orders, Payments) | Availability | `POST /checkout/{listing_id}` answered without a 5xx | **99%** | 1% of checkouts (about 10 a week at dev's traffic) |
| Checkout | Latency | the same requests answered within **2.5 s** | **95%** | 5% |

Not errors: a declined card (the payment page reports it; the checkout request itself succeeded), a 303 redirect (sign-in, or the item already sold), and 4xx answers to bad requests.

Checkout's latency bound is 2.5 s, not SC-002's 2 s, because the services' latency histograms have buckets at 1 s and 2.5 s and nothing between. Adding a 2 s bucket is an app change for later; until then SC-002 is checked with the 2.5 s bucket as an upper bound and the 1 s bucket as a lower one.

## Where they stand (measured 2026-12-02 22:40 UTC, `sv-dev`)

| SLI | Last 24 h | Last 7 days | Objective |
| --- | --- | --- | --- |
| Browse availability | 99.999% (130,703 requests) | 99.9996% (234,385) | 99.9%: met |
| Browse latency ≤ 250 ms | 99.99% | 99.99% | 99%: met |
| Checkout availability | 99.18% (487 checkouts) | **97.89%** (1,048) | 99%: **budget spent** over 7 days |
| Checkout latency ≤ 2.5 s | 99.6% | 98.2% | 95%: met |

The 7-day checkout availability includes the Dec 1 token bug (about 1 in 4 dev checkouts answered 503 between 03:09 and 05:25 UTC; app #33). That one incident spent more than the week's budget, so the objective reads as missed until it rolls out of the window on Dec 8. The last 24 hours (within budget) include two deliberate drills for the AI explainer and two slow-Stripe timeouts (fixed by app #35).

## Where to see them

The **Checkout path** dashboard in Grafana (`gitops/platform/observability/dashboards`) has an SLO row with the four SLIs over 7 days against their objectives, and checkout's error budget left. The queries are in that dashboard's `checkout.py`.

## Not yet

- **Recording rules and multi-window burn-rate alerts** (fast and slow burn) as `PrometheusRule` resources, and the timed fault injection that measures how long the fast-burn alert takes to fire and clear. Deferred with the rest of Ticket 4.4's full scope (Sprint 5). They become the baseline Project 2's detection is scored against.
- A 2 s histogram bucket for SC-002 (above).
- Browse and checkout in `sv-prod`, once its services are promoted.
