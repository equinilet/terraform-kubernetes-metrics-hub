output "namespace" {
  value       = local.namespace
  description = "Namespace the observability stack runs in."
}

output "grafana_datasource_name" {
  value       = local.grafana_datasource_name
  description = "Name of the provisioned Grafana Prometheus-compatible datasource."
}

output "tsdb_backend" {
  value       = var.mimir_enabled ? "mimir" : "victoriametrics"
  description = "Active metrics TSDB backend."
}

output "tsdb_service" {
  value       = local.tsdb_service
  description = "In-cluster Service name of the active TSDB."
}

output "tsdb_port" {
  value       = local.tsdb_port
  description = "Port of the active TSDB Service."
}

output "tsdb_query_url_in_cluster" {
  value       = "http://${local.tsdb_service}.${local.namespace}.svc.cluster.local:${local.tsdb_port}${var.mimir_enabled ? "/prometheus" : ""}"
  description = "Namespace-qualified Prometheus-compatible query URL for the active TSDB."
}

output "vmsingle_service" {
  value       = var.mimir_enabled ? null : local.vmsingle_service
  description = "VictoriaMetrics Service name when vmsingle is the active TSDB; null when Mimir is used."
}

output "vmsingle_port" {
  value       = var.mimir_enabled ? null : local.vmsingle_port
  description = "VictoriaMetrics port when vmsingle is the active TSDB; null when Mimir is used."
}

output "remote_write_url_in_cluster" {
  value       = "http://${local.tsdb_service}.${local.namespace}.svc.cluster.local:${local.tsdb_port}${local.tsdb_remote_write_path}"
  description = "Namespace-qualified remote-write endpoint for workloads inside this cluster."
}

output "remote_write_url_tailnet" {
  value       = var.tailscale_expose && var.tailnet_domain != null ? "https://${local.tsdb_tailnet_host}.${var.tailnet_domain}${local.tsdb_remote_write_path}" : null
  description = <<-EOT
    HTTPS remote-write endpoint reachable from other clusters over the tailnet
    when `tailscale_expose` is true and `tailnet_domain` is set; null otherwise.
    The Tailscale Ingress terminates HTTPS with a certificate for this hostname.
  EOT
}

output "grafana_tailnet_hostname" {
  value       = var.tailscale_expose && var.tailnet_domain != null ? "${local.namespace}-grafana.${var.tailnet_domain}" : null
  description = "MagicDNS name where Grafana is reachable when Tailscale exposure is enabled."
}

output "tailscale_expose" {
  value       = var.tailscale_expose
  description = "Whether the services are exposed on the tailnet."
}
