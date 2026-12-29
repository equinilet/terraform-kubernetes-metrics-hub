###############################################################################
# Grafana admin credentials
#
# Created as a Secret rather than passed through Helm values, so the password
# stays out of the release metadata that `helm get values` exposes.
###############################################################################

resource "kubernetes_secret_v1" "grafana_admin" {
  provider = kubernetes.cluster

  metadata {
    name      = "grafana-admin"
    namespace = local.namespace
  }

  type = "Opaque"

  data = {
    admin-user     = var.grafana_admin_user
    admin-password = var.grafana_admin_password
  }
}

###############################################################################
# Grafana
###############################################################################

resource "helm_release" "grafana" {
  provider = helm.cluster

  name = "grafana"

  # NOT grafana/grafana: that chart is marked `deprecated: true` (grafana/helm-charts
  # PR #4107) and 10.5.15 is its last release. This is the community-maintained
  # successor, still actively released. Values are compatible - verified by
  # rendering both charts with these exact settings.
  repository = "https://grafana-community.github.io/helm-charts"
  chart      = "grafana"
  version    = "13.2.7"

  namespace = local.namespace
  timeout   = var.helm_timeout

  values = [yamlencode({
    admin = {
      existingSecret = kubernetes_secret_v1.grafana_admin.metadata[0].name
    }

    persistence = {
      enabled          = true
      storageClassName = var.storage_class
      size             = var.grafana_storage_size
    }

    # Rendered into a ConfigMap the chart mounts as provisioning config.
    datasources = {
      "datasources.yaml" = {
        apiVersion = 1
        datasources = [
          {
            name      = local.grafana_datasource_name
            type      = "prometheus"
            url       = local.tsdb_query_url
            access    = "proxy"
            isDefault = true
            jsonData = {
              # Both VictoriaMetrics and Mimir expose a PromQL-compatible query
              # API, so the standard Prometheus datasource works without a
              # vendor-specific plugin.
              timeInterval = var.scrape_interval
            }
          },
        ]
      }
    }

    # ClusterIP, with the tailnet exposure handled by the Ingress further down.
    #
    # Deliberately NOT the `tailscale.com/expose` Service annotation. That path
    # is raw TCP forwarding with no TLS, so it serves Grafana over plain
    # http:// on port 80 and nothing listens on 443 - reachable, but not at the
    # https:// URL. A Tailscale Ingress terminates HTTPS with a real cert, which
    # is what a web UI wants.
    service = {
      type = "ClusterIP"

      labels = {
        "app.kubernetes.io/part-of" = "observability"
      }
    }

    resources    = var.grafana_resources
    nodeSelector = var.node_selector
    tolerations  = var.tolerations

    # Loads the ConfigMaps created in dashboards.tf as provisioned dashboards.
    # Off by default in the chart, so it has to be switched on explicitly.
    sidecar = {
      dashboards = {
        enabled         = true
        label           = local.dashboards_label
        searchNamespace = local.namespace
        # Dashboards are provisioned only from ConfigMaps. The chart's default
        # "both" makes k8s-sidecar list Secret resources too, which hangs in
        # sidecar 2.11 when the namespace has no matching Secrets.
        resource = "configmap"

        # The sidecar's Python TLS client rejects VKE's cluster CA under
        # Python 3.13+ strict X.509 validation ("invalid CA certificate"),
        # even though curl and the Go clients trust it. Relax only the strict
        # validation flag - normal chain/hostname verification remains enabled.
        # Without this the sidecar cannot list ConfigMaps and no dashboard is
        # loaded. Only the sidecar's call to 10.96.0.1 is affected.
        env = {
          DISABLE_X509_STRICT_VERIFICATION = "true"
        }
      }
    }
  })]

  depends_on = [
    kubernetes_secret_v1.grafana_admin,
    helm_release.vmsingle,
    helm_release.mimir,
    kubernetes_config_map_v1.dashboards,
  ]
}

###############################################################################
# vmalert - evaluates the rule groups against the TSDB
#
# Alertmanager runs as a sub-chart of the vmalert release; vmalert sends alerts
# to it, and Alertmanager routes them to the configured receiver.
###############################################################################

resource "helm_release" "vmalert" {
  provider = helm.cluster

  name       = "vmalert"
  repository = "https://victoriametrics.github.io/helm-charts"
  chart      = "victoria-metrics-alert"
  version    = "0.50.0"

  namespace = local.namespace
  timeout   = var.helm_timeout

  values = [yamlencode({
    server = {
      datasource = {
        url = local.tsdb_query_url
      }

      remoteWrite = {
        url = local.tsdb_remote_write_url
      }

      # vmalert's state restore path uses MetricsQL-specific queries
      # (default_rollup), which Mimir does not implement. Skip remoteRead when
      # Mimir is the backend; alert notifications and rule evaluation continue
      # normally, only state restoration across vmalert restarts is omitted.
      remoteRead = var.mimir_enabled ? {} : {
        url = local.tsdb_remote_read_url
      }

      # Without a notifier, vmalert refuses to start at all once any alert rule
      # is defined:
      #
      #   fatal: config contains alerting rules but neither `-notifier.url` nor
      #   `-notifier.config` nor `-notifier.blackhole` aren't set
      #
      # `blackhole` was the stopgap while no Alertmanager existed. Now that one
      # does, point at it - and do NOT reinstate blackhole alongside this, as
      # blackhole wins and silently discards every alert.
      notifier = {
        url = "http://${local.alertmanager_service}:${local.alertmanager_port}"
      }

      config = {
        alerts = {
          groups = concat(
            [
              for group in [
                # Generic cluster health rules.
                var.enable_default_rules ? local.alert_group : null,

                # Application-specific bundled rules, opt-in.
                var.enable_application_rules ? local.mailbox_watch_outlook_group : null,

                # Rules about the pipeline itself and rules that compare a series
                # against its own history rather than a fixed threshold.
                var.enable_default_rules ? local.pipeline_health_group : null,
                var.enable_default_rules ? local.anomaly_baseline_group : null,

                # Autoscaler scale-up failures and pods stuck unschedulable.
                var.enable_cluster_autoscaler_rules ? local.cluster_autoscaler_group : null,
              ] : group if group != null
            ],
            var.extra_alert_groups,
          )
        }
      }

      # vmalert's own /metrics. Not used by AlertsAbsent in rules.tf - that reads
      # the `ALERTS` series vmalert remote-writes into the TSDB - but without the
      # annotation vmalert is not a scrape target at all, so its evaluation
      # errors and scrape health are invisible (and TargetDown cannot cover it).
      podAnnotations = local.scrape_annotations.vmalert

      resources    = var.vmalert_resources
      nodeSelector = var.node_selector
      tolerations  = var.tolerations
    }

    alertmanager = {
      enabled = true

      # Pins the Service name so notifier.url above is stable.
      fullnameOverride = local.alertmanager_service

      config = local.alertmanager_config

      # Without this, notification state, silences and the notification log live
      # only in the pod's memory and vanish on every restart - including the
      # restart triggered by changing this very config.
      #
      # The chart stays in `deployment` mode, whose strategy is Recreate, which
      # is what a ReadWriteOnce volume needs.
      persistentVolume = {
        enabled          = true
        storageClassName = var.storage_class
        size             = var.alertmanager_storage_size
      }

      # Without this the volume mounts but is unusable. The Alertmanager image
      # runs as `nobody` (uid/gid 65534), while the Vultr CSI creates the volume
      # root-owned, so writes fail with EACCES - and Alertmanager does not
      # surface that as a startup error, it just silently never persists
      # silences or the notification log.
      #
      # fsGroup makes the kubelet chown the volume to gid 65534, which the
      # container already runs as. This relies on the driver honouring fsGroup;
      # Vultr's reports fsGroupPolicy: ReadWriteOnceWithFSType, which covers
      # this RWO filesystem volume.
      podSecurityContext = {
        enabled = true
        fsGroup = 65534
      }

      # Only mounted when a webhook exists, so the api_url_file path in the
      # config is never dangling.
      extraVolumes = local.slack_configured ? [{
        name = "slack-webhook"
        secret = {
          secretName = local.slack_secret_name
        }
      }] : []

      extraVolumeMounts = local.slack_configured ? [{
        name      = "slack-webhook"
        mountPath = "/etc/alertmanager/secrets"
        readOnly  = true
      }] : []

      # Alertmanager's own /metrics, which is what `AlertmanagerNotificationsFailing`
      # in rules.tf reads. Without the annotation the alert that tells you
      # delivery is broken has no data itself - the same blind spot one level
      # down.
      podAnnotations = local.scrape_annotations.alertmanager

      resources    = var.alertmanager_resources
      nodeSelector = var.node_selector
      tolerations  = var.tolerations
    }
  })]

  depends_on = [
    helm_release.vmsingle,
    helm_release.mimir,
    kubernetes_secret_v1.alertmanager_slack,
  ]
}
