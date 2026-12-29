###############################################################################
# Where things live
###############################################################################

variable "namespace" {
  type    = string
  default = "observability"

  description = <<-EOT
    Namespace for the observability stack. When Tailscale exposure is enabled,
    the hostname of an exposed Service is derived from `<namespace>-<service>`,
    so renaming this changes the MagicDNS names your remote_write endpoint uses.
  EOT
}

variable "create_namespace" {
  type    = bool
  default = true

  description = <<-EOT
    Create the namespace as part of this module. Set to false when the caller
    owns the namespace, for example to share it with other workloads or to
    manage Pod Security Admission labels externally.
  EOT
}

variable "namespace_labels" {
  type    = map(string)
  default = {}

  description = <<-EOT
    Additional labels applied to the namespace when `create_namespace` is true.
    Labels managed by the module (such as the privileged Pod Security label
    required by node-exporter) are merged with these values.
  EOT
}

###############################################################################
# Storage
###############################################################################

variable "storage_class" {
  type = string

  description = <<-EOT
    StorageClass for the TSDB, Grafana and Alertmanager volumes.

    Required, with no default, because the classes available depend on the
    cluster and provider and the failure is silent - the PVC simply never
    binds. The class must support ReadWriteOnce block storage and the minimum
    volume size it imposes; some providers reject volumes below 10Gi or 40Gi.
  EOT
}

variable "storage_size" {
  type    = string
  default = "100Gi"

  description = "Size of the VictoriaMetrics TSDB volume."
}

variable "retention" {
  type    = string
  default = "30d"

  description = <<-EOT
    VictoriaMetrics `vmsingle` metrics retention. Accepts a duration with a unit
    suffix (`30d`, `8w`, `1y`) or a bare number meaning months. Ignored when
    `mimir_enabled` is true.
  EOT
}

variable "grafana_storage_size" {
  type    = string
  default = "10Gi"

  description = "Size of the Grafana volume, which holds the SQLite DB and any uploaded dashboards."
}

###############################################################################
# Optional Mimir TSDB backend
#
# Mimir stores blocks in S3-compatible object storage instead of a local
# block-storage PVC. When disabled (the default), the module runs VictoriaMetrics
# vmsingle exactly as before.
###############################################################################

variable "mimir_enabled" {
  type    = bool
  default = false

  description = <<-EOT
    Deploy Grafana Mimir as the metrics TSDB instead of VictoriaMetrics
    vmsingle. Mimir stores metric blocks, ruler state and Alertmanager state in
    S3-compatible object storage.

    Requires Kubernetes >= 1.32 for the pinned mimir-distributed chart and an
    object storage bucket created outside this module. When false, vmsingle is
    deployed and the Mimir resources are omitted.

    The vmsingle data PVC is managed by Terraform. Enabling Mimir destroys that
    PVC if vmsingle was previously active; disabling Mimir creates a fresh PVC
    when returning to VictoriaMetrics.
  EOT
}

variable "mimir_s3_blocks_bucket" {
  type    = string
  default = null

  description = <<-EOT
    S3-compatible bucket for Mimir blocks storage. Required when
    `mimir_enabled` is true. It may be the same bucket as ruler/Alertmanager as
    long as the configured storage prefixes differ; the module defaults those
    prefixes to `blocks`, `ruler` and `alertmanager`.
  EOT
}

variable "mimir_s3_ruler_bucket" {
  type    = string
  default = null

  description = <<-EOT
    S3-compatible bucket for Mimir ruler and Alertmanager state. Required when
    `mimir_enabled` is true. It may be the same bucket as blocks if the
    storage prefixes differ.
  EOT
}

variable "mimir_s3_alertmanager_bucket" {
  type    = string
  default = null

  description = <<-EOT
    Optional separate bucket for Alertmanager state. Defaults to
    `mimir_s3_ruler_bucket`, matching the Mimir Helm chart's default behavior.
  EOT
}

variable "mimir_s3_blocks_prefix" {
  type    = string
  default = "blocks"

  description = <<-EOT
    Object storage prefix for Mimir blocks. Mimir requires this to differ from
    the ruler and Alertmanager prefixes when they share a bucket. Only letters
    and digits are allowed by Mimir; empty string means the bucket root.
  EOT

  validation {
    condition     = can(regex("^[A-Za-z0-9]*$", var.mimir_s3_blocks_prefix))
    error_message = "mimir_s3_blocks_prefix may contain only letters and digits."
  }
}

variable "mimir_s3_ruler_prefix" {
  type    = string
  default = "ruler"

  description = <<-EOT
    Object storage prefix for Mimir ruler state. Must differ from the blocks
    prefix when they share a bucket. Only letters and digits are allowed by
    Mimir; empty string means the bucket root.
  EOT

  validation {
    condition     = can(regex("^[A-Za-z0-9]*$", var.mimir_s3_ruler_prefix))
    error_message = "mimir_s3_ruler_prefix may contain only letters and digits."
  }
}

variable "mimir_s3_alertmanager_prefix" {
  type    = string
  default = "alertmanager"

  description = <<-EOT
    Object storage prefix for Mimir Alertmanager state. Must differ from the
    blocks prefix when they share a bucket. Only letters and digits are allowed
    by Mimir; empty string means the bucket root.
  EOT

  validation {
    condition     = can(regex("^[A-Za-z0-9]*$", var.mimir_s3_alertmanager_prefix))
    error_message = "mimir_s3_alertmanager_prefix may contain only letters and digits."
  }
}

variable "mimir_s3_endpoint" {
  type    = string
  default = null

  description = <<-EOT
    S3-compatible endpoint in hostname[:port] form. For example Wasabi:
      s3.eu-central-1.wasabisys.com
    For AWS S3 the endpoint can be omitted to use the regional AWS endpoint.
    A leading http:// or https:// and trailing slash are stripped; control HTTP
    vs HTTPS with `mimir_s3_insecure`.
  EOT
}

variable "mimir_s3_region" {
  type    = string
  default = null

  description = <<-EOT
    S3 region used for request signing, for example eu-central-1 for Wasabi or
    us-east-1 for AWS S3. Required when `mimir_enabled` is true.
  EOT
}

variable "mimir_s3_access_key_id" {
  type      = string
  default   = null
  sensitive = true

  description = <<-EOT
    S3 access key ID. Set together with `mimir_s3_secret_access_key`. Leave both
    null when using IAM roles / instance credentials (`native_aws_auth_enabled`
    or the AWS SDK default chain) instead of static keys. Stored in a Kubernetes
    Secret and injected as an environment variable, not written into the Mimir
    ConfigMap.
  EOT
}

variable "mimir_s3_secret_access_key" {
  type      = string
  default   = null
  sensitive = true

  description = "S3 secret access key. Set together with `mimir_s3_access_key_id`."
}

variable "mimir_s3_native_aws_auth_enabled" {
  type    = bool
  default = false

  description = <<-EOT
    Use the AWS SDK default credential chain (including IRSA, EC2 instance
    profiles and environment variables) instead of static access keys. Leave
    false when supplying `mimir_s3_access_key_id` and
    `mimir_s3_secret_access_key` for Wasabi or another S3-compatible provider.
  EOT
}

variable "mimir_s3_insecure" {
  type    = bool
  default = false

  description = "Use http:// instead of https:// for the S3 endpoint. Normally false for Wasabi and AWS S3."
}

variable "mimir_s3_tls_insecure_skip_verify" {
  type    = bool
  default = false

  description = "Skip TLS certificate verification when connecting to the S3 endpoint. Do not enable this for Wasabi or AWS S3."
}

variable "mimir_s3_bucket_lookup_type" {
  type    = string
  default = "auto"

  description = <<-EOT
    S3 bucket lookup style. Supported values are `auto`, `path` and
    `virtual-hosted`. Some S3-compatible providers require `path`.
  EOT

  validation {
    condition     = contains(["auto", "path", "virtual-hosted"], var.mimir_s3_bucket_lookup_type)
    error_message = "mimir_s3_bucket_lookup_type must be auto, path or virtual-hosted."
  }
}

variable "mimir_s3_storage_class" {
  type    = string
  default = null

  description = "Optional S3 storage class for uploaded blocks, for example STANDARD_IA on AWS. Leave null for the provider default."
}

variable "mimir_s3_extra_config" {
  type    = map(any)
  default = {}

  description = <<-EOT
    Additional flat keys merged into every Mimir S3 storage configuration
    (blocks, ruler and Alertmanager). Useful for provider-specific options such
    as `send_content_md5`, `sse` or timeouts. Values are rendered into the
    Mimir ConfigMap, so do not put credentials here; use the dedicated
    `mimir_s3_access_key_id` and `mimir_s3_secret_access_key` variables.
  EOT
}

variable "mimir_max_global_series_per_user" {
  type    = number
  default = 1000000

  description = <<-EOT
    Maximum in-memory series per tenant across the Mimir cluster. The
    single-tenant default in Mimir is 150000, which is too low for a cluster
    scraping Kubernetes and application metrics into the shared tenant. Set 0
    to disable the limit.
  EOT
}

variable "mimir_max_global_series_per_metric" {
  type    = number
  default = 0

  description = <<-EOT
    Maximum in-memory series per metric name across the Mimir cluster for the
    shared tenant. 0 disables the limit. This is the main cardinality guard:
    one runaway label pair cannot consume the whole per-user series budget.
  EOT
}

variable "mimir_max_label_names_per_series" {
  type    = number
  default = 30

  description = "Maximum number of label names accepted on a Mimir series."
}

variable "mimir_max_label_value_length" {
  type    = number
  default = 2048

  description = "Maximum accepted label value length in Mimir. Also applies to metric names."
}

variable "mimir_max_label_name_length" {
  type    = number
  default = 1024

  description = "Maximum accepted label name length in Mimir."
}

variable "metric_drop_labels" {
  type    = list(string)
  default = []

  description = <<-EOT
    Label names to drop as cardinality governance. With Mimir enabled they are
    configured as Mimir `limits.drop_labels`; with vmsingle they are applied as
    a `labeldrop` relabel rule on every built-in vmagent scrape job. Choose
    only labels that dashboards and alert rules do not rely on.
  EOT
}

variable "mimir_ingestion_rate" {
  type    = number
  default = 200000

  description = "Per-tenant Mimir ingestion rate limit in samples per second."
}

variable "mimir_ingestion_burst_size" {
  type    = number
  default = 2000000

  description = "Per-tenant Mimir ingestion burst size in samples."
}

variable "mimir_storage_size" {
  type    = string
  default = "10Gi"

  description = "Size of each local PVC used by Mimir components (ingester, compactor and store-gateway). Must satisfy the storage class minimum."
}

variable "mimir_extra_values" {
  type    = map(any)
  default = {}

  description = <<-EOT
    Additional top-level Helm values for the `mimir-distributed` chart. These
    are merged after the module defaults and can override component placement,
    replicas, resources or advanced Mimir settings. Merge is top-level: a key
    such as `ingester` replaces the module-provided block for that component, so
    include its required fields (placement, persistentVolume) if you override
    it. Prefer the dedicated S3 variables for storage configuration.
  EOT
}

###############################################################################
# Grafana access
###############################################################################

variable "grafana_admin_user" {
  type    = string
  default = "admin"

  description = "Grafana admin username."
}

variable "grafana_admin_password" {
  type      = string
  sensitive = true

  description = <<-EOT
    Grafana admin password. Stored in a Kubernetes Secret and referenced by the
    chart via `admin.existingSecret`, so it never lands in Helm release
    metadata. Note it will still be in Terraform state.
  EOT
}

variable "grafana_external_url" {
  type    = string
  default = null

  description = <<-EOT
    URL included in alert notification text. Defaults to the derived Tailscale
    Grafana URL when `tailscale_expose` is true, and is omitted from messages
    when no external URL is known. Set this when Grafana is reached through a
    non-Tailscale ingress, VPN or load balancer.
  EOT
}

###############################################################################
# Tailscale exposure
###############################################################################

variable "tailscale_expose" {
  type    = bool
  default = false

  description = <<-EOT
    Expose the TSDB and Grafana through Tailscale Ingress resources (HTTPS).

    Requires the Tailscale Kubernetes operator, its `tailscale.com` resources
    and the `tailscale` ingress class to already exist in the cluster. When
    false, both Services remain ClusterIP and no Tailscale resources or
    annotations are created. Enable this only when Tailscale is installed; use
    `grafana_external_url` and your own ingress/load balancer for other network
    paths.
  EOT
}

variable "tailnet_domain" {
  type    = string
  default = null

  description = <<-EOT
    Tailnet MagicDNS domain, for example `<your-tailnet>.ts.net`. Required when
    `tailscale_expose` is true; leave null when Tailscale is not used.
  EOT

  validation {
    condition     = var.tailnet_domain == null || length(trimspace(var.tailnet_domain)) > 0
    error_message = "tailnet_domain must be a non-empty MagicDNS domain when set."
  }
}

variable "alertmanager_resources" {
  type = object({
    requests = optional(map(string), {})
    limits   = optional(map(string), {})
  })
  default = {
    requests = { cpu = "50m", memory = "128Mi" }
    limits   = { cpu = "250m", memory = "256Mi" }
  }

  description = "Resources for Alertmanager."
}

variable "alertmanager_storage_size" {
  type    = string
  default = "10Gi"

  description = <<-EOT
    Size of the Alertmanager volume, which holds the notification log and
    silences so they survive a restart.

    Do not shrink this to match Alertmanager's actual (tiny) data footprint:
    the chart defaults to 50Mi and many block storage providers enforce larger
    minimum volume sizes, which would leave the PVC Pending forever.
  EOT
}

###############################################################################
# Alert delivery
#
# vmalert only speaks the Alertmanager API, so Slack (or anything else) is
# reached via Alertmanager rather than directly.
###############################################################################

variable "slack_webhook_url" {
  type      = string
  default   = null
  sensitive = true

  description = <<-EOT
    Slack incoming webhook URL. When set, Alertmanager is configured with a
    Slack receiver and this value is mounted from a Kubernetes Secret and read
    via `api_url_file`, so it never lands in the Alertmanager config ConfigMap.

    When null, Alertmanager still runs but uses a `devnull` receiver: rules are
    evaluated and alerts reach Alertmanager, they are simply not delivered.
  EOT
}

variable "slack_channel" {
  type    = string
  default = null

  description = "Slack channel to post to, e.g. \"#alerts\". Defaults to #alerts when a webhook is set."
}

variable "self_healing_slack_channel" {
  type    = string
  default = null

  description = "Slack channel for alerts the cluster is expected to resolve itself (e.g. NodeCPUOutlier). Defaults to the main Slack channel."
}

variable "expected_alerts_slack_channel" {
  type    = string
  default = null

  description = "Slack channel for known/expected conditions rather than action items (e.g. NamespaceCPUStepChange). Defaults to the main Slack channel."
}

###############################################################################
# Scraping
###############################################################################
variable "scrape_interval" {
  type    = string
  default = "30s"

  description = "Default scrape interval for the in-cluster vmagent."
}

variable "cluster_name" {
  type = string

  description = <<-EOT
    Value of the `cluster` label attached to every metric this cluster ships.

    Required, with no default, because the standard Kubernetes dashboards
    template on a `cluster` variable and filter every query by it. Without this
    the variable resolves to nothing and every panel renders blank.

    Other clusters shipping into the same TSDB should set the same label so the
    series remain distinguishable.
  EOT
}

variable "extra_scrape_configs" {
  type    = list(any)
  default = []

  description = "Additional Prometheus-format scrape_configs merged into the in-cluster vmagent."
}

variable "node_exporter_enabled" {
  type    = bool
  default = true

  description = <<-EOT
    Deploy node-exporter and scrape it for node CPU, memory, disk and network
    metrics. Disable only when node-exporter is provided by another component;
    both the DaemonSet and its scrape job are then omitted.
  EOT
}

###############################################################################
# Dashboards and alert rules
###############################################################################

variable "additional_dashboards" {
  type    = map(string)
  default = {}

  description = <<-EOT
    Additional Grafana dashboards to provision. The map key is the filename
    (must end in `.json`) and the value is the dashboard JSON content, usually
    loaded by the caller with `file(...)`. Each value becomes a ConfigMap; the
    ConfigMap name is the filename with `.json` removed. A caller-supplied key
    overrides a built-in dashboard with the same filename.
  EOT

  validation {
    condition = alltrue([
      for filename in keys(var.additional_dashboards) :
      can(regex("^[a-z0-9][a-z0-9.-]*[a-z0-9]\\.json$", filename))
    ])
    error_message = "Additional dashboard filenames must be DNS-safe lowercase names ending in .json (for example costs.json)."
  }
}

variable "enable_default_rules" {
  type    = bool
  default = true

  description = "Install the built-in cluster-health, pipeline-health and anomaly-baseline alert rule groups."
}

variable "enable_application_rules" {
  type    = bool
  default = false

  description = <<-EOT
    Install application-specific alert rules bundled with the module (currently
    the Outlook mailbox-watch rules). Leave false for generic deployments and
    supply your own rules through `extra_alert_groups`.
  EOT
}

variable "enable_cluster_autoscaler_rules" {
  type    = bool
  default = false

  description = <<-EOT
    Install alert rules for `cluster_autoscaler_*` metrics. Enable only when
    the cluster autoscaler is deployed and scraped in this cluster.
  EOT
}

variable "extra_alert_groups" {
  type    = list(any)
  default = []

  description = "Additional vmalert alert groups appended to the built-in rule groups."
}

###############################################################################
# Placement
###############################################################################

variable "network_policies_enabled" {
  type    = bool
  default = false

  description = <<-EOT
    Create default-deny ingress/egress NetworkPolicies for the observability
    namespace with explicit allowances for in-namespace traffic, the Tailscale
    operator namespace, DNS, public HTTPS, the Kubernetes API server port 6443
    and vmagent scraping. Requires a CNI that enforces NetworkPolicy (for example
    Calico or Cilium); on other CNIs the objects are accepted but not enforced.
  EOT
}

variable "network_policy_tailscale_namespace" {
  type    = string
  default = "tailscale"

  description = "Namespace containing the Tailscale operator and its proxy pods allowed to reach Grafana/TSDB."
}

variable "network_policy_internal_cidrs" {
  type    = list(string)
  default = ["10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "100.64.0.0/10"]

  description = <<-EOT
    Internal CIDRs vmagent may egress to for node/kubelet and cluster target
    scraping. The defaults cover RFC1918 and Tailscale CGNAT ranges; replace
    them with narrower node/pod CIDRs when the provider network is known.
  EOT
}

variable "node_selector" {
  type    = map(string)
  default = {}

  description = <<-EOT
    nodeSelector for the observability pods. Empty by default so the module is
    portable across clusters; set this to target a dedicated node pool when one
    exists.
  EOT
}

variable "tolerations" {
  type = list(object({
    key      = string
    operator = optional(string, "Equal")
    value    = optional(string)
    effect   = optional(string)
  }))
  default = []

  description = "Tolerations for every observability pod, matching any taints on the target node pool."
}

###############################################################################
# Resources
###############################################################################

variable "vmsingle_max_hourly_series" {
  type    = number
  default = 0

  description = <<-EOT
    VictoriaMetrics `storage.maxHourlySeries` cardinality limiter for the
    vmsingle backend. 0 disables the hourly limit. Counts unique new series per
    hour; existing series continue.
  EOT
}

variable "vmsingle_max_daily_series" {
  type    = number
  default = 0

  description = "VictoriaMetrics `storage.maxDailySeries` daily cardinality limiter. 0 disables it."
}

variable "vmsingle_max_labels_per_timeseries" {
  type    = number
  default = 30

  description = "VictoriaMetrics `maxLabelsPerTimeseries` limit for vmsingle."
}

variable "vmsingle_resources" {
  type = object({
    requests = optional(map(string), {})
    limits   = optional(map(string), {})
  })
  default = {
    requests = { cpu = "500m", memory = "2Gi" }
    limits   = { cpu = "2", memory = "6Gi" }
  }

  description = <<-EOT
    Resources for the TSDB. Memory matters more than CPU here: VictoriaMetrics
    caches index and metadata in RAM, and roughly 1-2 GB is sensible per few
    million active series. Size the node accordingly.
  EOT
}

variable "vmagent_resources" {
  type = object({
    requests = optional(map(string), {})
    limits   = optional(map(string), {})
  })
  default = {
    requests = { cpu = "100m", memory = "256Mi" }
    limits   = { cpu = "500m", memory = "1Gi" }
  }

  description = "Resources for the in-cluster scraper."
}

variable "grafana_resources" {
  type = object({
    requests = optional(map(string), {})
    limits   = optional(map(string), {})
  })
  default = {
    requests = { cpu = "100m", memory = "256Mi" }
    limits   = { cpu = "1", memory = "1Gi" }
  }

  description = "Resources for Grafana."
}

variable "vmalert_resources" {
  type = object({
    requests = optional(map(string), {})
    limits   = optional(map(string), {})
  })
  default = {
    requests = { cpu = "50m", memory = "128Mi" }
    limits   = { cpu = "500m", memory = "512Mi" }
  }

  description = "Resources for the alert rule evaluator."
}

variable "helm_timeout" {
  type    = number
  default = 600

  description = "Seconds to wait for each Helm release to become ready."
}
