# Short-name profile: prod
#
# Production profile matching the currently deployed central hub: Mimir on
# Wasabi object storage, dedicated observability node pool, Tailscale exposure,
# and the full built-in application/autoscaler rule sets. The cost dashboard is
# supplied by the calling stack through additional_dashboards.
namespace     = "observability"
storage_class = "vultr-block-storage"
cluster_name  = "eqinilet-main"

mimir_enabled      = true
mimir_storage_size = "10Gi"

mimir_s3_blocks_bucket            = "eqinilet-mimir"
mimir_s3_ruler_bucket             = "eqinilet-mimir"
mimir_s3_alertmanager_bucket      = "eqinilet-mimir"
mimir_s3_blocks_prefix            = "blocks"
mimir_s3_ruler_prefix             = "ruler"
mimir_s3_alertmanager_prefix      = "alertmanager"
mimir_s3_endpoint                 = "https://s3.eu-south-1.wasabisys.com"
mimir_s3_region                   = "eu-south-1"
mimir_s3_insecure                 = false
mimir_s3_tls_insecure_skip_verify = false

mimir_max_global_series_per_user   = 500000
mimir_max_global_series_per_metric = 50000
mimir_max_label_names_per_series   = 25
mimir_max_label_value_length       = 512
mimir_max_label_name_length        = 128
mimir_ingestion_rate               = 200000
mimir_ingestion_burst_size         = 2000000

metric_drop_labels = [
  "id",
  "name",
  "uid",
  "pod_template_hash",
  "controller_revision_hash",
  "pod_template_generation",
  "helm_sh_chart",
  "topology_kubernetes_io_region",
  "app_kubernetes_io_version",
]

# Fallback vmsingle settings if mimir_enabled is later switched off.
storage_size = "100Gi"
retention    = "30d"

grafana_storage_size      = "10Gi"
alertmanager_storage_size = "10Gi"

tailscale_expose = true
tailnet_domain   = "tail429efe.ts.net"

node_selector = {
  "vke.vultr.com/node-pool" = "observability"
}
tolerations = [{
  key      = "dedicated"
  operator = "Equal"
  value    = "observability"
  effect   = "NoSchedule"
}]

slack_channel                 = "#systems-alerts"
self_healing_slack_channel    = "#self-healing-system-alerts"
expected_alerts_slack_channel = "#expected-alerts"

enable_default_rules            = true
enable_application_rules        = true
enable_cluster_autoscaler_rules = true
network_policies_enabled        = true
node_exporter_enabled           = true

# Not in this profile:
#   mimir_s3_access_key_id / mimir_s3_secret_access_key
#   grafana_admin_password
#   slack_webhook_url
# Supply these through environment-specific secrets/TF_VAR_.
