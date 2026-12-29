resource "kubernetes_namespace_v1" "observability" {
  count    = var.create_namespace ? 1 : 0
  provider = kubernetes.cluster

  metadata {
    name   = local.namespace
    labels = local.namespace_labels
  }
}

moved {
  from = kubernetes_namespace_v1.observability
  to   = kubernetes_namespace_v1.observability[0]
}

###############################################################################
# VictoriaMetrics single-node TSDB (default)
#
# Used unless `mimir_enabled` selects the object-storage-backed Mimir backend
# in mimir.tf. It keeps its TSDB on a block-storage PVC and is cheaper on RAM
# per series, which suits small clusters.
###############################################################################

# Terraform owns the vmsingle volume so it is removed when Mimir is enabled
# instead of being left behind by Helm/StatefulSet default retention. The chart
# mounts it via existingClaim below.
resource "kubernetes_persistent_volume_claim_v1" "vmsingle" {
  count    = var.mimir_enabled ? 0 : 1
  provider = kubernetes.cluster

  metadata {
    name      = local.vmsingle_pvc_name
    namespace = local.namespace

    labels = {
      app                          = "server"
      "app.kubernetes.io/instance" = "vmsingle"
      "app.kubernetes.io/name"     = "victoria-metrics-single"
    }
  }

  spec {
    access_modes       = ["ReadWriteOnce"]
    storage_class_name = var.storage_class

    resources {
      requests = {
        storage = var.storage_size
      }
    }
  }
}

resource "helm_release" "vmsingle" {
  provider = helm.cluster
  count    = var.mimir_enabled ? 0 : 1

  depends_on = [kubernetes_persistent_volume_claim_v1.vmsingle]

  name       = "vmsingle"
  repository = "https://victoriametrics.github.io/helm-charts"
  chart      = "victoria-metrics-single"
  version    = "0.48.0"

  namespace = local.namespace
  timeout   = var.helm_timeout

  values = [yamlencode({
    server = {
      retentionPeriod = var.retention

      extraArgs = {
        "storage.maxHourlySeries" = tostring(var.vmsingle_max_hourly_series)
        "storage.maxDailySeries"  = tostring(var.vmsingle_max_daily_series)
        "maxLabelsPerTimeseries"  = tostring(var.vmsingle_max_labels_per_timeseries)
      }

      persistentVolume = {
        enabled          = true
        existingClaim    = local.vmsingle_pvc_name
        storageClassName = var.storage_class
        size             = var.storage_size
      }

      # Left at the chart's default headless ClusterIP. Exposure is handled by
      # the dedicated Service below, because this chart has no
      # `loadBalancerClass` option - and without that set at creation the Vultr
      # CCM races the Tailscale operator and provisions a real, billable Vultr
      # LB on a public IP.
      service = {
        type = "ClusterIP"
      }

      # Nothing scrapes this pod unless it carries the annotation, because
      # vmagent's `kubernetes-pods` job keeps only annotated pods. That makes
      # every rule about VictoriaMetrics' own health (cardinality, ingestion,
      # query errors) unevaluable, and unevaluable rules are indistinguishable
      # from healthy ones.
      podAnnotations = local.scrape_annotations.vmsingle

      resources    = var.vmsingle_resources
      nodeSelector = var.node_selector
      tolerations  = var.tolerations
    }
  })]
}

moved {
  from = helm_release.vmsingle
  to   = helm_release.vmsingle[0]
}

###############################################################################
# Tailscale-exposed Service for the TSDB
#
# Separate from the chart's Service for one reason: the chart cannot set
# `loadBalancerClass`, and that field must be present at creation or the Vultr
# CCM claims the Service first and provisions a public load balancer.
#
# The selector mirrors the chart's own pod labels. If the chart ever renames
# them, this Service stops selecting the pod - which shows up as an empty
# Endpoints list rather than a crash, so check endpoints if the tailnet
# hostname resolves but nothing answers.
###############################################################################

resource "kubernetes_service_v1" "vmsingle" {
  provider = kubernetes.cluster
  count    = var.mimir_enabled ? 0 : 1

  metadata {
    # Named `vmsingle` on purpose: the Tailscale hostname is derived as
    # <namespace>-<service>, giving observability-vmsingle.<tailnet>, which is
    # what remote_write_url_tailnet advertises to the dev cluster's shipper.
    name      = "vmsingle"
    namespace = local.namespace
  }

  spec {
    type = "ClusterIP"

    selector = {
      app                          = "server"
      "app.kubernetes.io/instance" = "vmsingle"
      "app.kubernetes.io/name"     = "victoria-metrics-single"
    }

    port {
      name        = "http"
      port        = local.vmsingle_port
      target_port = "http"
      protocol    = "TCP"
    }
  }

  depends_on = [helm_release.vmsingle]
}

moved {
  from = kubernetes_service_v1.vmsingle
  to   = kubernetes_service_v1.vmsingle[0]
}

###############################################################################
# vmagent - scrapes the infra cluster and writes into the local TSDB
###############################################################################

resource "helm_release" "vmagent" {
  provider = helm.cluster

  name       = "vmagent"
  repository = "https://victoriametrics.github.io/helm-charts"
  chart      = "victoria-metrics-agent"
  version    = "0.49.0"

  namespace = local.namespace
  timeout   = var.helm_timeout

  values = [yamlencode({
    config = {
      global = {
        scrape_interval = var.scrape_interval

        # The standard Kubernetes dashboards template on a `cluster` variable
        # populated from `label_values(kube_node_info, cluster)`, and then
        # filter every query by `cluster="$cluster"`. With no such label the
        # variable resolves to nothing and the panels render blank.
        #
        # The dev cluster's shipper sets the same label, so both end up
        # distinguishable in the shared TSDB.
        external_labels = {
          cluster = var.cluster_name
        }
      }

      scrape_configs = [
        for scrape_config in concat(
          # Kubernetes API server, kubelet and the standard cluster components.
          [
            {
              job_name              = "kubernetes-apiservers"
              kubernetes_sd_configs = [{ role = "endpoints" }]
              scheme                = "https"
              tls_config            = { ca_file = "/var/run/secrets/kubernetes.io/serviceaccount/ca.crt" }
              bearer_token_file     = "/var/run/secrets/kubernetes.io/serviceaccount/token"
              relabel_configs = [
                {
                  source_labels = ["__meta_kubernetes_namespace", "__meta_kubernetes_service_name", "__meta_kubernetes_endpoint_port_name"]
                  action        = "keep"
                  regex         = "default;kubernetes;https"
                },
              ]
            },
            {
              job_name              = "kubernetes-nodes"
              scheme                = "https"
              tls_config            = { ca_file = "/var/run/secrets/kubernetes.io/serviceaccount/ca.crt" }
              bearer_token_file     = "/var/run/secrets/kubernetes.io/serviceaccount/token"
              kubernetes_sd_configs = [{ role = "node" }]
              # Deliberately no `labelmap` of the node labels here. The default
              # node pool carries ~40 `feature.node.kubernetes.io/*` labels from
              # node-feature-discovery, and mapping them onto the target pushes
              # each series to ~55 labels. VictoriaMetrics discards any series
              # above `-maxLabelsPerTimeseries` (default 30), so those samples are
              # dropped at ingest: the target shows `up` on /targets yet nothing
              # ever lands in the TSDB. Only the `node` label is kept, so these
              # kubelet metrics stay joinable with kube_node_info.
              relabel_configs = [
                {
                  source_labels = ["__meta_kubernetes_node_name"]
                  action        = "replace"
                  target_label  = "node"
                },
              ]
            },
            {
              job_name              = "kubernetes-pods"
              kubernetes_sd_configs = [{ role = "pod" }]
              relabel_configs = [
                {
                  source_labels = ["__meta_kubernetes_pod_annotation_prometheus_io_scrape"]
                  action        = "keep"
                  regex         = "true"
                },
                {
                  source_labels = ["__meta_kubernetes_pod_annotation_prometheus_io_path"]
                  action        = "replace"
                  target_label  = "__metrics_path__"
                  regex         = "(.+)"
                },
                {
                  source_labels = ["__address__", "__meta_kubernetes_pod_annotation_prometheus_io_port"]
                  action        = "replace"
                  regex         = "([^:]+)(?::\\d+)?;(\\d+)"
                  replacement   = "$1:$2"
                  target_label  = "__address__"
                },
                { action = "labelmap", regex = "__meta_kubernetes_pod_label_(.+)" },
                {
                  source_labels = ["__meta_kubernetes_namespace"]
                  action        = "replace"
                  target_label  = "namespace"
                },
                {
                  source_labels = ["__meta_kubernetes_pod_name"]
                  action        = "replace"
                  target_label  = "pod"
                },
              ]
            },
            # CoreDNS exposes its metrics on the kube-dns Service's metrics port.
            # It does not set prometheus.io annotations, so the generic pod-scrape
            # job never sees it. Keep the job name "coredns" to match the standard
            # CoreDNS dashboard's job variable.
            {
              job_name              = "coredns"
              kubernetes_sd_configs = [{ role = "endpoints" }]
              relabel_configs = [
                {
                  source_labels = ["__meta_kubernetes_namespace", "__meta_kubernetes_service_name", "__meta_kubernetes_endpoint_port_name"]
                  action        = "keep"
                  regex         = "kube-system;kube-dns;metrics"
                },
                {
                  source_labels = ["__meta_kubernetes_namespace"]
                  action        = "replace"
                  target_label  = "namespace"
                },
                {
                  source_labels = ["__meta_kubernetes_service_name"]
                  action        = "replace"
                  target_label  = "service"
                },
                {
                  source_labels = ["__meta_kubernetes_pod_name"]
                  action        = "replace"
                  target_label  = "pod"
                },
                {
                  source_labels = ["__meta_kubernetes_endpoint_node_name"]
                  action        = "replace"
                  target_label  = "node"
                },
              ]
            },
          ],

          # node-exporter is deployed by this module (VKE does not ship it).
          # Scrape it so the starter alert rules about node CPU, memory and disk
          # have data.
          var.node_exporter_enabled ? [
            {
              job_name              = "node-exporter"
              kubernetes_sd_configs = [{ role = "pod" }]
              relabel_configs = [
                {
                  source_labels = ["__meta_kubernetes_pod_label_app_kubernetes_io_name"]
                  action        = "keep"
                  regex         = "prometheus-node-exporter"
                },
                { action = "labelmap", regex = "__meta_kubernetes_pod_label_(.+)" },
                {
                  source_labels = ["__meta_kubernetes_pod_node_name"]
                  action        = "replace"
                  target_label  = "node"
                },
              ]
            },
          ] : [],

          # cAdvisor lives on the kubelet at /metrics/cadvisor, NOT at /metrics.
          # The `kubernetes-nodes` job above scrapes /metrics, which does not
          # carry container_* at all - without this separate job there are no
          # per-container CPU or memory series, and every pod/resource panel on
          # the standard dashboards is blank.
          [
            {
              job_name              = "kubernetes-cadvisor"
              scheme                = "https"
              metrics_path          = "/metrics/cadvisor"
              tls_config            = { ca_file = "/var/run/secrets/kubernetes.io/serviceaccount/ca.crt" }
              bearer_token_file     = "/var/run/secrets/kubernetes.io/serviceaccount/token"
              kubernetes_sd_configs = [{ role = "node" }]
              # No node-label `labelmap` here either - see the kubernetes-nodes
              # job above. On this job it is doubly damaging: the ~40 mapped
              # feature labels pushed container_* series over the 30-label cap,
              # so containers on the default node pool had no CPU or memory data
              # at all while the (feature-label-free) observability node did.
              relabel_configs = [
                {
                  source_labels = ["__meta_kubernetes_node_name"]
                  action        = "replace"
                  target_label  = "node"
                },
              ]
            },
          ],

          # kube-state-metrics: kube_* object state, required by essentially every
          # standard Kubernetes dashboard.
          #
          # Note there are deliberately NO label-rewriting relabels here. kube_*
          # metrics already carry their own `namespace`, `pod`, `node` and
          # `created_by_name` labels describing the object they are about. Adding
          # `target_label = "namespace"` from pod service discovery would overwrite
          # that with the namespace the KSM *pod* runs in, collapsing every object
          # in the cluster into one namespace on the dashboards.
          [
            {
              job_name              = "kube-state-metrics"
              kubernetes_sd_configs = [{ role = "pod" }]
              relabel_configs = [
                {
                  source_labels = ["__meta_kubernetes_pod_label_app_kubernetes_io_name"]
                  action        = "keep"
                  regex         = "kube-state-metrics"
                },
                # The pod exposes several ports; only `http` serves metrics.
                {
                  source_labels = ["__meta_kubernetes_pod_container_port_name"]
                  action        = "keep"
                  regex         = "http"
                },
              ]
            },
          ],

          var.extra_scrape_configs,
          ) : merge(
          scrape_config,
          !var.mimir_enabled && length(var.metric_drop_labels) > 0 ? {
            metric_relabel_configs = concat(
              try(scrape_config.metric_relabel_configs, []),
              [{
                action = "labeldrop"
                regex  = local.metric_drop_labels_regex
              }]
            )
          } : {}
        )
      ]
    }

    remoteWrite = [
      {
        url = "${local.tsdb_base_url}${local.tsdb_remote_write_path}"
      },
    ]

    resources    = var.vmagent_resources
    nodeSelector = var.node_selector
    tolerations  = var.tolerations
  })]

  depends_on = [helm_release.vmsingle, helm_release.mimir]
}
