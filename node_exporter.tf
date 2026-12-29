###############################################################################
# node-exporter
#
# VKE does not ship node-exporter, so without this there are no node-level CPU,
# memory, filesystem or network series at all - the `up` series from kubelet
# covers "is the node up", but nothing else. The starter alert rules depend on
# these metrics, so this is a prerequisite rather than a nice-to-have.
###############################################################################

resource "helm_release" "node_exporter" {
  provider = helm.cluster
  count    = var.node_exporter_enabled ? 1 : 0

  name       = "node-exporter"
  repository = "https://prometheus-community.github.io/helm-charts"
  chart      = "prometheus-node-exporter"
  version    = "4.59.0"

  namespace = local.namespace
  timeout   = var.helm_timeout

  values = [yamlencode({
    # A DaemonSet must run on every node, so it deliberately does NOT get the
    # observability nodeSelector or the pool toleration. The chart's default
    # toleration is `{effect: NoSchedule}`, which already covers the
    # `dedicated=observability:NoSchedule` taint, so it lands on the
    # observability node too.
    nodeSelector = {}

    # A DaemonSet has to fit on EVERY node, including ones with no CPU
    # headroom left. The workload pool here runs at ~98% CPU requested, so the
    # original 50m request meant two of the three pods sat Pending forever -
    # and the cluster-autoscaler ignores DaemonSet pods, so it never scales up
    # to make room. node-exporter genuinely uses only a few millicores, so keep
    # the request negligible rather than letting it block the DaemonSet.
    resources = {
      requests = { cpu = "10m", memory = "32Mi" }
      limits   = { cpu = "250m", memory = "192Mi" }
    }

    # Scraped by vmagent via pod service discovery, which relies on the pod
    # carrying `app.kubernetes.io/name: prometheus-node-exporter`.
    service = {
      port = 9100
    }
  })]
}

moved {
  from = helm_release.node_exporter
  to   = helm_release.node_exporter[0]
}
