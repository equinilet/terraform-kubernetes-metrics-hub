###############################################################################
# Grafana dashboards
#
# The Grafana chart's sidecar watches for ConfigMaps carrying a label and
# mounts whatever JSON they contain as provisioned dashboards. So the dashboards
# ship as ConfigMaps rather than being baked into chart values, which keeps the
# ~100KB of JSON per dashboard in its own file instead of inside HCL.
#
# Files under ./dashboards fall into two groups.
#
# 1. The standard community "Kubernetes / Views" set (grafana.com dashboard IDs
#    15757-15762), fetched verbatim, plus the API server and CoreDNS dashboards.
#    These expect the following metric families:
#
#      kube-state-metrics  -> kube_*       (object state)
#      node-exporter       -> node_*       (node resources)
#      kubelet cAdvisor    -> container_*  (per-container CPU/memory)
#      kube-apiserver      -> apiserver_*  (API server dashboard)
#      coredns             -> coredns_*    (CoreDNS dashboard)
#
#    The first three are covered by this module; if one of these dashboards has
#    an empty panel, check which of those families is missing rather than
#    assuming the dashboard is broken.
#
# 2. Caller-supplied dashboards, passed through `additional_dashboards`.
#    This is how optional integration-specific dashboards (for example the
#    cost-exporter dashboard) are provisioned without shipping them in the hub
#    module.
###############################################################################

locals {
  built_in_dashboard_files = fileset("${path.module}/dashboards", "*.json")

  built_in_dashboards = {
    for file in local.built_in_dashboard_files :
    file => file("${path.module}/dashboards/${file}")
  }

  # Additional dashboards use the source filename as the map key; the key must
  # end in .json because the ConfigMap name is derived by stripping that suffix.
  dashboard_files = merge(local.built_in_dashboards, var.additional_dashboards)

  dashboards_label = "grafana_dashboard"
}

resource "kubernetes_config_map_v1" "dashboards" {
  for_each = local.dashboard_files

  provider = kubernetes.cluster

  metadata {
    # ConfigMap names must be DNS-safe; the filenames already are.
    name      = trimsuffix(each.key, ".json")
    namespace = local.namespace

    labels = {
      (local.dashboards_label) = "1"
    }
  }

  data = {
    (each.key) = each.value
  }
}
