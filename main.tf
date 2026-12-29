terraform {
  required_version = ">= 1.6"

  required_providers {
    # Deploys *into* a cluster, so the client config comes from the caller
    # through the `helm.cluster` and `kubernetes.cluster` provider aliases.
    helm = {
      source                = "hashicorp/helm"
      version               = "~> 3.2"
      configuration_aliases = [helm.cluster]
    }

    kubernetes = {
      source                = "hashicorp/kubernetes"
      version               = "~> 3.2"
      configuration_aliases = [kubernetes.cluster]
    }
  }
}

locals {
  namespace = var.namespace

  namespace_labels = merge(
    # node-exporter uses hostPath and hostNetwork, which Pod Security Admission
    # rejects below the privileged profile. Only request that profile when the
    # exporter is actually deployed; callers can add or override labels.
    var.node_exporter_enabled ? {
      "pod-security.kubernetes.io/enforce" = "privileged"
    } : {},
    var.namespace_labels,
  )

  # Defaults set by the VictoriaMetrics chart. Referenced by Grafana and
  # vmalert, which both need to reach the TSDB over the in-cluster service.
  vmsingle_service = "vmsingle-victoria-metrics-single-server"
  vmsingle_port    = 8428
  # Stable PVC name matching the chart's old StatefulSet volumeClaimTemplate,
  # so an existing vmsingle volume is adopted rather than orphaned on upgrade.
  vmsingle_pvc_name = "server-volume-vmsingle-victoria-metrics-single-server-0"

  # Optional Mimir gateway. The module creates a dedicated Service named
  # `mimir` in front of the chart's gateway pods so exposure and Tailscale
  # handling match the vmsingle path.
  mimir_service = "mimir"
  mimir_port    = 80

  # Active TSDB endpoint. With Mimir enabled, the Mimir gateway exposes the
  # Prometheus query API under /prometheus and remote write at /api/v1/push.
  # With the default VictoriaMetrics backend, the query/remote-write endpoints
  # stay at the service root as before.
  tsdb_service  = var.mimir_enabled ? local.mimir_service : local.vmsingle_service
  tsdb_port     = var.mimir_enabled ? local.mimir_port : local.vmsingle_port
  tsdb_base_url = "http://${local.tsdb_service}:${local.tsdb_port}"

  # Service name used for external/Tailscale hostnames. vmsingle has a separate
  # exposure Service named `vmsingle`; Mimir uses its dedicated `mimir` Service.
  tsdb_exposed_service = var.mimir_enabled ? local.mimir_service : "vmsingle"
  tsdb_exposed_port    = var.mimir_enabled ? local.mimir_port : local.vmsingle_port

  tsdb_query_url = var.mimir_enabled ? "${local.tsdb_base_url}/prometheus" : local.tsdb_base_url

  # vmalert appends /api/v1/write to remoteWrite.url (and /api/v1/query to
  # remoteRead.url). For Mimir the gateway provides a compatibility route at
  # /api/v1/write that forwards to the distributor's /api/v1/push, and the
  # remoteRead URL must point at the Prometheus query API base.
  tsdb_remote_write_url = local.tsdb_base_url
  tsdb_remote_read_url  = local.tsdb_base_url

  grafana_datasource_name = var.mimir_enabled ? "Mimir" : "VictoriaMetrics"

  metric_drop_labels_regex = join("|", var.metric_drop_labels)

  tsdb_remote_write_path = var.mimir_enabled ? "/api/v1/push" : "/api/v1/write"

  # Grafana's own Service, as named by the Grafana chart. Port 80 on the
  # Service, which fronts the container's 3000.
  grafana_service = "grafana"
  grafana_port    = 80

  # Short names; the Tailscale operator appends the MagicDNS domain.
  grafana_tailnet_host = "${local.namespace}-grafana"
  tsdb_tailnet_host    = "${local.namespace}-${local.tsdb_exposed_service}"

  # URL shown in alert notifications. Caller-provided URLs win; otherwise
  # derive one from the Tailscale exposure when a domain is configured.
  grafana_url = var.grafana_external_url != null ? var.grafana_external_url : (
    var.tailscale_expose && var.tailnet_domain != null ? "https://${local.grafana_tailnet_host}.${var.tailnet_domain}" : null
  )

  # Prometheus-style scrape annotations for the stack's own pods.
  #
  # vmagent's `kubernetes-pods` job (victoria_metrics.tf) keeps only pods
  # annotated `prometheus.io/scrape: "true"`, and none of the VictoriaMetrics
  # charts set that themselves. Without these, vmsingle, vmalert and Alertmanager
  # are never scraped: every rule over their self-metrics evaluates over nothing,
  # and a rule with no data is silent rather than red - which is how
  # `VictoriaMetricsTooManySeries` could sit at NoData indefinitely while looking
  # like a healthy rule. Verify with `vm_cache_entries` in vmui.
  #
  # The ports are CONTAINER ports, not Service ports: pod discovery rewrites
  # __address__ to <pod-ip>:<prometheus.io/port>, so a Service port here would
  # scrape the wrong thing (or nothing).
  scrape_annotations = {
    # vmalert's -httpListenAddr default is :8880. Recent releases also serve
    # :8080, but 8880 is the port every release binds, so it is the safe one to
    # annotate.
    vmalert = {
      "prometheus.io/scrape" = "true"
      "prometheus.io/port"   = "8880"
      "prometheus.io/path"   = "/metrics"
    }

    # Alertmanager's own listenAddress, chart default 0.0.0.0:9093.
    alertmanager = {
      "prometheus.io/scrape" = "true"
      "prometheus.io/port"   = "9093"
      "prometheus.io/path"   = "/metrics"
    }

    # Same port the Grafana datasource and the Tailscale Service already target.
    vmsingle = {
      "prometheus.io/scrape" = "true"
      "prometheus.io/port"   = tostring(local.vmsingle_port)
      "prometheus.io/path"   = "/metrics"
    }
  }
}
