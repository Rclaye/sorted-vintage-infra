# T114 (Ticket 4.4): the Argo CD notifications controller posts deployment annotations to Grafana.
output "grafana_admin_password" {
  description = "Grafana's admin password, for the Argo CD notifications Secret (argocd-bootstrap)."
  value       = local.grafana_admin_password
  sensitive   = true
}
