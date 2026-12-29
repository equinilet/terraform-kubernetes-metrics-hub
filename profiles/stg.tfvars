# Short-name profile: stg
#
# Staging mirrors the production Mimir/object-storage shape but uses its own
# prefixes in the shared Wasabi bucket so it does not collide with prod blocks.
namespace     = "observability-stg"
storage_class = "vultr-block-storage"
cluster_name  = "mes-stg"

mimir_enabled      = true
mimir_storage_size = "10Gi"

# Same Wasabi bucket as prod, distinct prefixes. Mimir prefixes allow only
# letters and digits.
mimir_s3_blocks_bucket            = "eqinilet-mimir"
mimir_s3_ruler_bucket             = "eqinilet-mimir"
mimir_s3_alertmanager_bucket      = "eqinilet-mimir"
mimir_s3_blocks_prefix            = "stgblocks"
mimir_s3_ruler_prefix             = "stgruler"
mimir_s3_alertmanager_prefix      = "stgalertmanager"
mimir_s3_endpoint                 = "https://s3.eu-south-1.wasabisys.com"
mimir_s3_region                   = "eu-south-1"
mimir_s3_insecure                 = false
mimir_s3_tls_insecure_skip_verify = false

# Staging limits are deliberately below production, but still far above a
# single-node default. Raise these as staging load grows.
mimir_max_global_series_per_user   = 300000
mimir_max_global_series_per_metric = 50000
mimir_max_label_names_per_series   = 25
mimir_max_label_value_length       = 512
mimir_max_label_name_length        = 128
mimir_ingestion_rate               = 50000
mimir_ingestion_burst_size         = 500000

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

tailscale_expose = true
tailnet_domain   = "tail429efe.ts.net"

enable_default_rules            = true
enable_application_rules        = false
enable_cluster_autoscaler_rules = false
network_policies_enabled        = true
node_exporter_enabled           = true

# Not in this profile:
#   mimir_s3_access_key_id / mimir_s3_secret_access_key
#   grafana_admin_password
#   slack_webhook_url
# Supply these through environment-specific secrets/TF_VAR_.
