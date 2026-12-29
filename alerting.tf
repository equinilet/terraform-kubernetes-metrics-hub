###############################################################################
# Alert delivery
#
# vmalert's `notifier.url` must speak the Alertmanager API - it POSTs to
# <url>/api/v2/alerts. Slack incoming webhooks do NOT implement that, so Slack
# is reached by running Alertmanager and letting it fan out.
#
# The Alertmanager is the sub-chart inside victoria-metrics-alert, enabled via
# `alertmanager.enabled` in the vmalert release (see grafana.tf).
###############################################################################

locals {
  # Pinned with `alertmanager.fullnameOverride` so notifier.url does not depend
  # on the chart's release-name-derived naming.
  alertmanager_service = "alertmanager"
  alertmanager_port    = 9093

  slack_configured = var.slack_webhook_url != null

  slack_secret_name = one(kubernetes_secret_v1.alertmanager_slack[*].metadata[0].name)

  # One Slack receiver per delivery channel. `slack` is the default bucket for
  # every alert not explicitly routed below; `self-healing` and `expected` carry
  # the alerts that are deliberate-and-expected rather than human-actionable.
  #
  # Every receiver shares the single incoming webhook (mounted at api_url_file)
  # and differs only in the `channel` it posts to. That relies on the Slack app
  # the webhook belongs to being permitted to post to all three channels: a
  # legacy "pinned to one channel" webhook cannot be overridden from the payload
  # and would silently keep posting to the default channel.
  default_slack_channel = coalesce(var.slack_channel, "#alerts")

  slack_channels = {
    slack        = local.default_slack_channel
    self-healing = coalesce(var.self_healing_slack_channel, local.default_slack_channel)
    expected     = coalesce(var.expected_alerts_slack_channel, local.default_slack_channel)
  }

  # Shared message body so a formatting change cannot drift between channels.
  slack_base_text = <<-EOT
    {{ range .Alerts -}}
    *{{ .Labels.alertname }}*{{ if .Labels.node }} on `{{ .Labels.node }}`{{ end }}{{ if .Labels.cluster }} [{{ .Labels.cluster }}]{{ end }}
    {{ .Annotations.summary }}
    {{ .Annotations.description }}
    {{ end -}}
  EOT

  slack_text = local.grafana_url != null ? "${local.slack_base_text}View in Grafana: ${local.grafana_url}\n" : local.slack_base_text

  slack_receivers = [
    for name, channel in local.slack_channels : {
      name = name
      slack_configs = [{
        channel = channel

        # Read the webhook from a mounted secret rather than inlining it, so it
        # is not readable by anyone who can `kubectl get configmap` in this
        # namespace.
        api_url_file = "/etc/alertmanager/secrets/webhook-url"

        send_resolved = true
        color         = "{{ if eq .Status \"firing\" }}danger{{ else }}good{{ end }}"

        title = "{{ if eq .Status \"firing\" }}FIRING{{ else }}RESOLVED{{ end }}: {{ .CommonLabels.alertname }} ({{ .Alerts | len }})"

        text = local.slack_text
      }]
    }
  ]

  alertmanager_config = {
    global = {
      resolve_timeout = "5m"
    }

    route = {
      receiver = local.slack_configured ? "slack" : "devnull"

      # `cluster` is worth grouping on because multiple clusters may ship into
      # the same TSDB, so the same alertname can fire from two clusters at once.
      group_by = ["alertname", "cluster", "node"]

      group_wait      = "30s"
      group_interval  = "5m"
      repeat_interval = "4h"

      routes = concat(
        [
          # Watchdog (rules.tf) is always firing by design, so it must not inherit
          # the 4h repeat: that would post "nothing is wrong" six times a day and
          # train everyone to ignore the channel. One message a day is enough to
          # show the delivery path still works, and if it stops arriving the silence
          # is itself the alert. It lands in expected-alerts because a healthy
          # pipeline is an expected condition, not an action item.
          {
            matchers        = ["alertname=\"Watchdog\""]
            receiver        = local.slack_configured ? "expected" : "devnull"
            repeat_interval = "24h"
          },
          # A node CPU outlier is something the cluster should react to by itself
          # (autoscaler / rescheduling), so it lands in the self-healing channel.
          {
            matchers = ["alertname=\"NodeCPUOutlier\""]
            receiver = local.slack_configured ? "self-healing" : "devnull"
          },
        ],
        # Application-specific route, only present with the bundled rules.
        [
          for route in [var.enable_application_rules ? {
            matchers = ["alertname=\"OutlookMailboxWatchPushesAbsent\""]
            receiver = local.slack_configured ? "expected" : "devnull"
          } : null] : route if route != null
        ],
        [
          {
            matchers = ["alertname=\"NamespaceCPUStepChange\""]
            receiver = local.slack_configured ? "expected" : "devnull"
          },
        ],
      )
    }

    # When Slack is configured there is one receiver per channel; otherwise a
    # single devnull receiver keeps the config well-typed. Alertmanager accepts
    # an empty slack_configs list on the devnull receiver, it just has nothing
    # to send through.
    receivers = local.slack_configured ? local.slack_receivers : [{
      name          = "devnull"
      slack_configs = []
    }]
  }
}

resource "kubernetes_secret_v1" "alertmanager_slack" {
  count = local.slack_configured ? 1 : 0

  provider = kubernetes.cluster

  metadata {
    name      = "alertmanager-slack"
    namespace = local.namespace
  }

  type = "Opaque"

  data = {
    "webhook-url" = var.slack_webhook_url
  }
}
