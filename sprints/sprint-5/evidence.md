# Sprint 5: evidence

Measured results for Sprint 5's drills and success criteria. Each drill's expected result was written down before it ran, in the pull request that started it.

## T123: the burn-rate alert drill, 2026-12-12

The fast-burn and slow-burn alerts for checkout availability (gitops #123, `platform/observability/alerts/slo-burn.yaml`), tested with a real fault in `sv-dev`. Prod untouched.

### The fault

The same bad deploy as Sprint 4's incident 5: dev Orders' `PAYMENTS_URL` pointed at `http://payments-v2`, which does not exist (gitops #124), so every checkout answers 503 at the BFF. Reverted by gitops #125.

### Predicted, before the drill (gitops #123)

- `CheckoutAvailabilityFastBurn` (sv-dev) fires within about 15 minutes of the deploy landing: about 7 failed checkouts at 47 an hour.
- `CheckoutAvailabilitySlowBurn` fires only if the fault lasts more than about 22 minutes.
- No browse alert fires; browsing doesn't touch Orders.
- After the revert lands, the fast alert clears within about 5 minutes, the slow one within about 30.

### What happened (UTC)

| Time | Event |
| --- | --- |
| 18:02:48 | The bad Orders pod is ready |
| 18:06:02 | The first checkout fails (503) |
| 18:27:04 | `CheckoutAvailabilityFastBurn` fires, **24 min 16 s** after the deploy (1-hour ratio 17.9%, 5-minute 50%); in Alertmanager at 18:27:07 |
| 18:45:34 | `CheckoutAvailabilitySlowBurn` fires, **42 min 46 s** after the deploy |
| 20:21:31 | The fixed Orders pod is ready (the revert merged late: the fault ran 2 h 19 min) |
| about 20:25:40 | The fast alert leaves Alertmanager, **about 4 min 10 s** after the fix |
| 20:48:44 | The slow alert leaves Alertmanager, **27 min 13 s** after the fix (30-minute ratio 5.3%) |

No browse alert fired. Clearing matched the prediction; firing took longer than predicted.

### Why firing was slower than predicted

- **The traffic generator runs in a 2-hour cycle** (20 to 85 checkouts an hour). The prediction used the average, 47; the fault landed at the quiet end, about 20 an hour, and the 1-hour window still held about 45 good checkouts from the previous peak.
- **`rate()` cannot see a series' first increment.** The BFF's 503 counter first appeared at 1, so the first failure never counted.
- **The fast alert dropped out briefly whenever 5 minutes passed with no checkout**: the 5-minute ratio is then empty, and the alert's condition false. It was firing in 427 of about 456 15-second samples. For a service this quiet that is acceptable: no requests is no proof that it is still broken.

The RED dashboards (T087) show the same fault: Orders' `/orders` and the BFF's `/checkout/{listing_id}` at 100% 5xx between two deploy markers, and no calls reaching Payments.

## T096: Notifications outage (SC-007), 2026-12-13

**SC-007:** with Notifications stopped for 30 minutes, every sale completes, and every queued email is delivered within 5 minutes of recovery. Dev only; prod untouched. Plan and expected results in gitops #135.

### What happened (UTC)

| Time | Event |
| --- | --- |
| 01:05:16 | Notifications at 0 replicas (gitops #135); `notifications.orders` has no consumer |
| 01:05–01:38 | 32 checkouts at the BFF, all 200; 31 orders created and closed, 25 paid and 6 declined by the generator on purpose; 31 PaymentIntents; 35 Stripe webhooks, all 200; no 5xx; no error in Orders' log |
| 01:38:53 | 25 messages waiting in `notifications.orders`, one per paid order; no email sent since 01:05 |
| 01:40:10.7 | Notifications back (gitops #136) and consuming; 26 orders queued by then |
| 01:40:12.6 | The last of the backlog's **52 emails** is in Mailpit, 2 for each of the 26 orders |
| 01:40:13 | The pod reports Ready |
| 01:40:17 | The queue is empty |

- **Every sale completed** during the 35-minute outage.
- **Every queued email was delivered within 2 s of Notifications starting**, before Kubernetes reported it Ready. Target: 5 minutes.
- **None was lost or doubled:** 52 in Notifications' log and 52 in Mailpit; every order has exactly one buyer and one seller email.
- **`notifications.orders.dead`** held 7 messages before the drill and 7 after. Where those 7 came from is a separate check, as is the live test of a message failing five times (quickstart step 7, open since Ticket 3.6).

Mailpit serves its API under `/dev/` in dev (`MP_WEBROOT`), so `/api/v1/messages` answers 404: use `/dev/api/v1/messages`.

## T095: checkout latency at baseline traffic (SC-002), 2026-12-13

**SC-002:** with the traffic generator at its baseline rate, 95% of checkouts complete in under 2 seconds, excluding time on the payment page.

### How it was measured

The traffic generator runs at its baseline shape around the clock in dev (`BASE_RPS` 0.5, `PEAK_RPS` 2, a 120-minute cycle), so there is no separate load run: the measurement reads the BFF's latency histograms over a window with no drill and no deploy. `make loadtest-baseline`, named in tasks.md, was not added: it would only start the load the generator already provides.

A checkout is two requests at the BFF, with Stripe's payment page between them (excluded):

1. `POST /checkout/{listing_id}`: reserve the item, create the order and the PaymentIntent, return the payment page;
2. `GET /orders/{order_id}`: the order page the buyer lands on after paying.

The histograms have buckets at 0.5 s, 1 s and 2.5 s and none at 2 s (`docs/slo.md`), so the result counts requests within a bucket instead of quoting an interpolated p95.

### Result

20:30 to 00:30 UTC on 2026-12-12/13: four hours, two full traffic cycles.

| Request | Requests | Within 0.5 s | Within 1 s | 5xx |
| --- | --- | --- | --- | --- |
| `POST /checkout/{listing_id}` | about 200 | 185 (92.5%) | **200 (100%)** | 0 |
| `GET /orders/{order_id}` | about 200 | **200 (100%)** | 200 (100%) | 0 |

**Pass, with room:** every checkout took at most 1 s and every order page at most 0.5 s, so every checkout completed within 1.5 s, not just 95% of them. Each of the 29 fifteen-minute windows over the seven hours to 01:45 also had 100% of checkouts within 1 s, the busiest (about 26 checkouts) included.

These are the BFF's server-side timings: they leave out the ingress and TLS, which the generator sees but does not publish. On one host that is milliseconds.
