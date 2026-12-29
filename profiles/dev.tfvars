# Short-name profile: dev
#
# Lightweight, local-TSDB environment. Use this where cost and footprint matter
# more than long-term retention or object-storage durability.
namespace     = "observability"
storage_class = "vultr-block-storage-hdd"
cluster_name  = "mes-dev"

# VictoriaMetrics single-node; no Wasabi/S3 dependency for dev.
mimir_enabled = false
storage_size  = "30Gi"
retention     = "14d"

# VictoriaMetrics cardinality limits: unique new series per hour/day and the
# per-series label-name cap. Existing series continue; over-limit new series are
# dropped by the storage cardinality limiter.
vmsingle_max_hourly_series         = 100000
vmsingle_max_daily_series          = 400000
vmsingle_max_labels_per_timeseries = 25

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

grafana_storage_size      = "10Gi"
alertmanager_storage_size = "10Gi"

vmsingle_resources = {
  requests = {
    cpu    = "250m"
    memory = "1Gi"
  }
  limits = {
    cpu    = "1"
    memory = "2Gi"
  }
}

enable_default_rules            = true
enable_application_rules        = false
enable_cluster_autoscaler_rules = false
network_policies_enabled        = true
node_exporter_enabled           = true
tailscale_expose                = false

# Not in this profile:
#   grafana_admin_password
#   slack_webhook_url
# Supply these through environment-specific secrets/TF_VAR_.
