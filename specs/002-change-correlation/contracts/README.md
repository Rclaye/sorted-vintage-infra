# Contracts: Change Correlation and Release Log Intelligence

**Feature**: [../spec.md](../spec.md) · **Plan**: [../plan.md](../plan.md) · **Data model**: [../data-model.md](../data-model.md)

| File | Purpose |
| --- | --- |
| [correlator.openapi.yaml](./correlator.openapi.yaml) | HTTP interface for the in-cluster `correlator` service (Alertmanager webhook, read-only query API, health and metrics) |
| [evidence-bundle.schema.json](./evidence-bundle.schema.json) | JSON Schema (Draft 2020-12) for offline replay evidence bundles and pre-registered Failure Lab scenario labels |

## Network and trust boundaries

- **Inbound webhook (`POST /webhooks/alertmanager`)**: internal cluster traffic only from Alertmanager in `monitoring` (`http://correlator.sv-dev.svc.cluster.local:8000/webhooks/alertmanager`). No public ingress route is exposed. Protected by a shared `X-Webhook-Token` optional header or namespace-scoped NetworkPolicy (no end-user JWT).
- **Read-only queries (`GET /correlations*`, `GET /templates/new`)**: internal cluster / SSH port-forward inspection only. All data returned is already redacted (`FR-012`).
- **Kubernetes API permissions**: **none** (`automountServiceAccountToken: false`, zero `Role`/`ClusterRole` bindings) per `SC-005` and Constitution Principle VIII.
- **Outbound reads (HTTP GET only)**:
  - Prometheus: `http://kube-prometheus-stack-prometheus.monitoring:9090/api/v1/query_range` and `/api/v1/query`
  - Loki: `http://loki.monitoring:3100/loki/api/v1/query_range`
  - Tempo (optional health/trace inspection): `http://tempo.monitoring:3200`
- **Outbound writes (observability stack only)**:
  - Structured JSON verdict lines written to stdout (ingested by Alloy → Loki)
  - Grafana annotations: `POST http://kube-prometheus-stack-grafana.monitoring/api/annotations` using scoped Basic Auth credentials mounted from a Kubernetes Secret
  - Prometheus scrapes `GET /metrics` directly via `ServiceMonitor`
