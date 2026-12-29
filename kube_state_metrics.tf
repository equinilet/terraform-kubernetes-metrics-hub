###############################################################################
# kube-state-metrics
#
# Almost every standard Kubernetes dashboard queries `kube_*` series -
# pod phase, deployment replicas, container restarts, PVC status. Those come
# from kube-state-metrics, which VKE does not ship and nothing else provides;
# kubelet and node-exporter only cover resource usage, not object state.
###############################################################################

resource "helm_release" "kube_state_metrics" {
  provider = helm.cluster

  name       = "kube-state-metrics"
  repository = "https://prometheus-community.github.io/helm-charts"
  chart      = "kube-state-metrics"
  version    = "8.6.0"

  namespace = local.namespace
  timeout   = var.helm_timeout

  values = [yamlencode({
    resources = {
      requests = { cpu = "50m", memory = "128Mi" }
      limits   = { cpu = "250m", memory = "384Mi" }
    }

    nodeSelector = var.node_selector
    tolerations  = var.tolerations

    # kube-state-metrics does not export node labels by default, so the Costs
    # dashboard had no way to attribute Vultr compute spend to a node pool -
    # `kube_node_info` carries only kubelet/system fields. This adds
    # `kube_node_labels`, which is what makes the compute attribution join
    # possible.
    #
    # Allowlisted explicitly rather than all node labels: node labels are
    # per-node values so the cardinality here is trivial, but an open allowlist
    # would also pull in anything added later (a cluster can accumulate dozens
    # of labels, including driver and feature-discovery ones), and every one of
    # them would land on every kube_node_labels series.
    metricLabelsAllowlist = [
      "nodes=[vke.vultr.com/node-pool,vke.vultr.com/version,role,node.kubernetes.io/instance-type,topology.kubernetes.io/region]",
    ]
  })]
}
