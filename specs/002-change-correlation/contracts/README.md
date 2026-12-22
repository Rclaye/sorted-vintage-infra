# Contracts: Change Correlation and Release Log Intelligence

**Feature**: [../spec.md](../spec.md) · **Plan**: [../plan.md](../plan.md) · **Data model**: [../data-model.md](../data-model.md)

| File | Purpose |
| --- | --- |
| [correlator.openapi.yaml](./correlator.openapi.yaml) | HTTP interface for the in-cluster `correlator` service (Alertmanager webhook, read-only query API, health and metrics) |
| [evidence-bundle.schema.json](./evidence-bundle.schema.json) | JSON Schema (Draft 2020-12) for offline replay evidence bundles and pre-registered Failure Lab scenario labels |

## Network and trust boundaries

- **Inbound webhook (`POST /webhooks/alertmanager`)**: internal cluster traffic only from Alertmanager in `monitoring` (`http://correlator.sv-dev.svc.cluster.local/webhooks/alertmanager`). No public ingress route is exposed. Requires `Authorization: Bearer <token>`, one static token from the Terraform-created Secret `correlator-webhook` (in `sv-dev` for the service, in `monitoring` for Alertmanager's `credentials_file`). `correlator` has no end users, so this replaces the template's Keycloak check; a missing or wrong token gets 401.
- **Read-only queries (`GET /correlations*`, `GET /templates/new`)**: internal cluster / SSH port-forward inspection only, with the same token. Only `/healthz` and `/metrics` are open. All data returned is already redacted (`FR-012`).
- **Kubernetes API permissions**: **none** (`automountServiceAccountToken: false`, zero `Role`/`ClusterRole` bindings) per `SC-005` and Constitution Principle VIII.
- **Outbound reads (HTTP GET only)**:
  - Prometheus: `http://kube-prometheus-stack-prometheus.monitoring:9090/api/v1/query_range` and `/api/v1/query`
  - Loki: `http://loki.monitoring:3100/loki/api/v1/query_range`
  - Tempo (optional health/trace inspection): `http://tempo.monitoring:3200`
- **Outbound writes (observability stack only)**:
  - Structured JSON verdict lines written to stdout (ingested by Alloy → Loki)
  - Grafana annotations: `POST http://kube-prometheus-stack-grafana.monitoring/api/annotations` using Basic Auth from the Terraform-created Secret `correlator-grafana` in `sv-dev`. It is Grafana's admin account, as for Argo CD's notifications (T114); an account with fewer rights stays that task's follow-up
  - Prometheus scrapes `GET /metrics` directly via `ServiceMonitor`
