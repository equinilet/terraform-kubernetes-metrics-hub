locals {
  # Starter ruleset. Deliberately small and dependency-free: everything here
  # uses metrics the in-cluster vmagent already scrapes (node-exporter plus the
  # `up` series), so the rules produce real signal on day one rather than
  # sitting permanently in NoData.
  alert_group = {
    name = "cluster-health"

    rules = [
      # The VictoriaMetrics-specific self-metric rule is omitted when Mimir is
      # the active TSDB; Mimir does not expose vm_cache_entries.
      for rule in [
        {
          alert = "NodeDown"
          # `up` is 1 per successfully scraped target; a node's absence shows up
          # as its kubelet/node-exporter targets going to 0.
          expr = "up{job=~\"kubernetes-nodes|node-exporter\"} == 0"
          for  = "5m"
          labels = {
            severity = "critical"
          }
          annotations = {
            summary     = "Node {{ $labels.node }} is not reachable"
            description = "{{ $labels.job }} target {{ $labels.instance }} on node {{ $labels.node }} has been down for 5 minutes."
          }
        },
        {
          alert = "TargetDown"
          expr  = "up == 0"
          for   = "15m"
          labels = {
            severity = "warning"
          }
          annotations = {
            summary     = "Scrape target {{ $labels.instance }} is down"
            description = "Job {{ $labels.job }} has been failing to scrape for 15 minutes."
          }
        },
        {
          alert = "NodeHighCPU"
          expr  = "100 - (avg by (node) (rate(node_cpu_seconds_total{mode=\"idle\"}[5m])) * 100) > 85"
          for   = "15m"
          labels = {
            severity = "warning"
          }
          annotations = {
            summary     = "Node {{ $labels.node }} CPU above 85%"
            description = "Sustained CPU saturation for 15 minutes. This cluster has little headroom, so the autoscaler may need to add nodes."
          }
        },
        {
          alert = "NodeHighMemory"
          expr  = "(1 - (node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes)) * 100 > 95"
          for   = "15m"
          labels = {
            severity = "warning"
          }
          annotations = {
            summary     = "Node {{ $labels.node }} memory above 95%"
            description = "Memory pressure for 15 minutes - pods on this node are at risk of eviction."
          }
        },
        {
          alert = "NodeDiskFillingUp"
          # Ignore pseudo-filesystems and the read-only overlay mounts.
          expr = "(1 - (node_filesystem_avail_bytes{fstype!~\"tmpfs|overlay|squashfs\"} / node_filesystem_size_bytes{fstype!~\"tmpfs|overlay|squashfs\"})) * 100 > 85"
          for  = "30m"
          labels = {
            severity = "warning"
          }
          annotations = {
            summary     = "Filesystem {{ $labels.device }} on {{ $labels.node }} is {{ printf \"%.0f\" $value }}% full"
            description = "Sustained above 85% for 30 minutes. Vultr block storage can be expanded online, but the filesystem must then be grown."
          }
        },
        {
          alert = "KubePersistentVolumeFillingUp"
          expr  = "kubelet_volume_stats_available_bytes / kubelet_volume_stats_capacity_bytes * 100 < 15"
          for   = "30m"
          labels = {
            severity = "warning"
          }
          annotations = {
            summary     = "PVC {{ $labels.persistentvolumeclaim }} in {{ $labels.namespace }} is below 15% free"
            description = "Includes the VictoriaMetrics TSDB. Expand the PVC and the volume will grow online, but check retention before doing so."
          }
        },
        {
          alert = "KubePersistentVolumeInodesFillingUp"
          # Inodes are a separate ceiling from bytes, and the rule above only sees
          # bytes: a volume can be mostly empty and still refuse new files once its
          # inode table is full, which is how a database or a mail spool dies while
          # `df -h` looks healthy. kubelet exports no `available_inodes`, so this is
          # the used ratio - the same numbers the nodes/namespaces dashboards plot.
          expr = "kubelet_volume_stats_inodes_used / kubelet_volume_stats_inodes * 100 > 85"
          for  = "30m"
          labels = {
            severity = "warning"
          }
          annotations = {
            summary     = "PVC {{ $labels.persistentvolumeclaim }} in {{ $labels.namespace }} is above 85% of its inodes"
            description = "Sustained above 85% for 30 minutes. Deleting bytes does not necessarily free inodes, so check for many small files before expanding the volume."
          }
        },
        {
          alert = "VictoriaMetricsTooManySeries"
          expr  = "vm_cache_entries{type=\"storage/hour_metric_ids\"} > 5000000"
          for   = "1h"
          labels = {
            severity = "warning"
          }
          annotations = {
            summary     = "VictoriaMetrics is tracking over 5M active series"
            description = "Cardinality is growing. Consider dropping high-cardinality labels or scaling the TSDB."
          }
        },
        {
          alert = "PodCrashLooping"
          expr  = "increase(kube_pod_container_status_restarts_total[15m]) >= 3"
          for   = "5m"
          labels = {
            severity = "warning"
          }
          annotations = {
            summary     = "Pod {{ $labels.namespace }}/{{ $labels.pod }} is crash-looping"
            description = "Pod {{ $labels.namespace }}/{{ $labels.pod }} (container {{ $labels.container }}) has restarted {{ $value }} times in the last 15 minutes."
          }
        },
      ] : rule if !(var.mimir_enabled && rule.alert == "VictoriaMetricsTooManySeries")
    ]
  }

  # Outlook mailbox-watch (MES-304) has no Pub/Sub hop: Graph posts change
  # notifications straight to the webhook, so there is no GCP delivery metric to
  # alert on the way Gmail's google_monitoring_alert_policy does. Alert instead on
  # the app's own counters at /v1/metrics, which the metrics shipper remote-writes
  # into this TSDB. Two alerts, mirroring Gmail's WebhookErrors / NoPushes split:
  #
  #   * WebhookErrors  - the webhook is being called and refusing the call.
  #   * PushesAbsent   - the counter exists (pod up, shipping) but is flat, i.e.
  #                      no push arrived for the window. Silence here is ambiguous:
  #                      a lapsed Graph subscription (the client owns renewal,
  #                      MES-297) and a quiet mailbox look identical.
  mailbox_watch_outlook_group = {
    name = "mailbox-watch-outlook"

    rules = [
      {
        alert = "OutlookMailboxWatchWebhookErrors"
        # A whole-POST rejection (bad clientState, unknown subscription, malformed
        # body) increments this counter with the stable reason code. Per-entry
        # skips inside an otherwise-accepted batch are reported to PostHog, not
        # here, so this fires only when the entire call is refused.
        expr = "increase(mes_mailbox_watch_pushes_rejected_total{provider=\"outlook\"}[15m]) > 0"
        for  = "5m"
        labels = {
          severity = "warning"
        }
        annotations = {
          summary     = "Outlook mailbox-watch webhook is refusing pushes"
          description = "Rejections by code: {{ $labels.code }} (provider {{ $labels.provider }})."
        }
      },
      {
        alert = "OutlookMailboxWatchPushesAbsent"
        # `increase(...) == 0` over 6h means the pod is up and shipping but no
        # push was accepted. When the pod (or shipper) is down there are no recent
        # samples, so this expression yields nothing and TargetDown covers that
        # case instead - avoiding a false "silence" from an unscraped counter.
        expr = "increase(mes_mailbox_watch_pushes_received_total{provider=\"outlook\"}[6h]) == 0"
        labels = {
          severity = "critical"
        }
        annotations = {
          summary     = "No Outlook mailbox-watch pushes received in 6h"
          description = "A lapsed Graph subscription and a quiet mailbox look identical; check the client's renewal chain (MES-297)."
        }
      },
    ]
  }

  # ---------------------------------------------------------------------------
  # Pipeline health
  #
  # Every rule in this file is silent when its input disappears: a threshold on
  # a metric that stopped arriving evaluates to nothing, forever, and looks
  # exactly like a healthy system. These rules exist to make that visible, and
  # they matter more than any cleverer detection below.
  # ---------------------------------------------------------------------------

  # Jobs that must always have targets: the dedicated scrape configs in
  # victoria_metrics.tf, minus the annotation-driven `kubernetes-pods` job
  # (whose targets come and go with the workloads that opt in).
  #
  # node-exporter is only listed when it is actually scraped, because a rule
  # over an exporter that is switched off fires forever - a permanent false
  # alarm is worse than the gap it was meant to cover.
  scrape_jobs = concat(
    [
      "kubernetes-apiservers",
      "kubernetes-nodes",
      "kubernetes-cadvisor",
      "kube-state-metrics",
      "coredns",
    ],
    var.node_exporter_enabled ? ["node-exporter"] : [],
  )

  pipeline_health_group = {
    name = "pipeline-health"

    rules = [
      {
        alert = "Watchdog"
        # Always firing, on purpose. It is the one series that proves the whole
        # path works - vmalert evaluates, Alertmanager routes, Slack delivers -
        # and alerting.tf routes it on a 24h repeat so it does not read as an
        # incident. Its absence is the signal, not its presence.
        expr = "vector(1)"
        labels = {
          severity = "none"
        }
        annotations = {
          summary     = "Alerting pipeline is alive"
          description = "Deliberately always-firing. If this stops arriving, vmalert, Alertmanager or notification delivery is broken - and nothing inside this cluster can tell you that."
        }
      },
      {
        alert = "AlertsAbsent"
        # vmalert remote-writes `ALERTS` back into the TSDB (server.remoteWrite in
        # grafana.tf). Because Watchdog always fires, that series must always
        # exist: if it vanishes, vmalert stopped evaluating or stopped writing -
        # it does NOT mean the cluster went quiet.
        expr = "absent_over_time(ALERTS{alertname=\"Watchdog\"}[15m])"
        for  = "5m"
        labels = {
          severity = "critical"
        }
        annotations = {
          summary     = "vmalert is not writing ALERTS series"
          description = "No Watchdog sample for 15 minutes. vmalert is down, failing every evaluation, or unable to remote-write to the TSDB."
        }
      },
      {
        alert = "AlertmanagerNotificationsFailing"
        # Needs Alertmanager's own /metrics, hence podAnnotations in grafana.tf.
        expr = "increase(alertmanager_notifications_failed_total[15m]) > 0"
        for  = "5m"
        labels = {
          severity = "critical"
        }
        annotations = {
          summary     = "Alertmanager cannot deliver notifications"
          description = "Integration {{ $labels.integration }} is failing ({{ $labels.reason }}). Alerts are firing but not reaching the receiver."
        }
      },
      {
        alert = "ScrapeJobVanished"
        # `up == 0` (TargetDown, above) needs a target to exist. When a job drops
        # out of discovery entirely - a broken relabel, lost RBAC, a renamed
        # label - no `up` series is written at all, so TargetDown stays silent
        # forever and every rule depending on that job goes quiet with it.
        #
        # label_set() is load-bearing: absent_over_time() returns an unlabelled
        # series, so without it several vanished jobs would collapse into a
        # single indistinguishable alert and $labels.job would render empty.
        expr = join(" or ", [
          for j in local.scrape_jobs :
          # PromQL, used by Mimir, has no label_set(); label_replace() adds the
          # job label to the unlabelled absent_over_time() result instead.
          var.mimir_enabled ? format(
            "label_replace(absent_over_time(up{job=%q}[15m]), \"job\", %q, \"\", \"\")",
            j, j,
          ) : format("label_set(absent_over_time(up{job=%q}[15m]), \"job\", %q)", j, j)
        ])
        for = "5m"
        labels = {
          severity = "critical"
        }
        annotations = {
          summary     = "No scrape results at all for job {{ $labels.job }}"
          description = "vmagent has written no `up` series for this job for 15 minutes. Discovery, RBAC or vmagent itself is broken."
        }
      },
      {
        alert = "MailboxWatchCounterMissing"
        # The counterpart of OutlookMailboxWatchPushesAbsent: that rule uses
        # increase(...) == 0, which cannot distinguish "no pushes arrived" from
        # "the series is not being written".
        #
        # The `and` clause is what keeps this from being noise: it requires the
        # series to have existed at some point in the last 7 days, so this fires
        # on a REGRESSION, not on "this provider was never wired up here".
        #
        # That distinction is not hypothetical. As of 2026-12 the counter exists
        # only with provider="gmail" (thousands of samples over 7d) and no
        # provider="outlook" series has ever been scraped in this cluster. A
        # plain absent_over_time() rule fires forever on that, which is exactly
        # the permanent-false-alarm failure this group exists to avoid. If the
        # Outlook watch is meant to run in this cluster, that is a separate
        # question about the app, not about this rule.
        expr = "absent_over_time(mes_mailbox_watch_pushes_received_total{provider=\"outlook\"}[1h]) and (count_over_time(mes_mailbox_watch_pushes_received_total{provider=\"outlook\"}[7d]) > 0)"
        for  = "5m"
        labels = {
          severity = "warning"
        }
        annotations = {
          summary     = "Outlook mailbox-watch counter has disappeared"
          description = "The series used to be scraped and has now been absent for an hour, so PushesAbsent is evaluating over nothing. Check that the app is still shipping /v1/metrics."
        }
      },
    ]
  }

  # ---------------------------------------------------------------------------
  # Baseline / anomaly rules
  #
  # These compare a series against its own history instead of a fixed number, so
  # they catch "unusual for us" rather than "unusual in general": a node that
  # always idles at 15% is uninteresting at 25%, and a node that always runs at
  # 80% is interesting at 95%.
  #
  # They use MetricsQL rollups that upstream Prometheus does not have. That is
  # safe for vmalert specifically - it validates expressions with
  # `metricsql.Parse` (app/vmalert/config/types.go) and VictoriaMetrics executes
  # the query - so this is not a panel-only trick. Both pinned charts run
  # VictoriaMetrics v1.153.0, which provides all of them.
  # ---------------------------------------------------------------------------

  # Shared sub-expressions, so a fixed-threshold rule and the outlier rule
  # beside it cannot drift apart about what they measure.
  node_cpu_pct = "100 - (avg by (node, cluster) (rate(node_cpu_seconds_total{mode=\"idle\"}[5m])) * 100)"

  namespace_cpu_cores = "sum by (cluster, namespace) (rate(container_cpu_usage_seconds_total{container!=\"\"}[5m]))"

  # `offset` goes inside the selector: it is only valid on a selector or a
  # subquery, so `sum(...) offset 1w` would not parse.
  namespace_cpu_cores_last_week = "sum by (cluster, namespace) (rate(container_cpu_usage_seconds_total{container!=\"\"}[5m] offset 1w))"

  anomaly_baseline_group = {
    name = "anomaly-baseline"

    rules = [
      for rule in [
        {
          alert = "NodeCPUOutlier"
          # outlier_iqr_over_time() returns the latest sample ONLY when it falls
          # outside q25-1.5*IQR .. q75+1.5*IQR of the window, so the series is
          # present exactly when the current point is a Tukey outlier for that
          # node. The `and` clause is a floor: a node idling at 2% that touches 8%
          # is a statistical outlier and still not worth waking anyone for.
          #
          # No `for` on purpose. `for` holds a rule pending only while it stays
          # true, and a point outlier is gone by the next evaluation - with
          # `for = 5m` this alert could never fire at all.
          expr = "outlier_iqr_over_time((${local.node_cpu_pct})[1h:]) > 0 and ${local.node_cpu_pct} > 40"
          labels = {
            severity = "warning"
          }
          annotations = {
            summary     = "Node {{ $labels.node }} CPU {{ printf \"%.0f\" $value }}% is an outlier vs its own last hour"
            description = "Outside the robust band for this node. NodeHighCPU is the fixed-85% version, which is blind on a node that normally runs hot."
          }
        },
        {
          alert = "ContainerMemoryTrajectoryRising"
          # predict_linear() projects the last hour of growth 4h forward; if that
          # projection crosses 90% of the container's limit it is on course for an
          # OOMKill. Ratio-based, so it works whatever the limit is, and it fires
          # before the kernel does.
          #
          # The comparison is written as a DIVISION by the limit, not
          # `> 0.9 * on (...) group_left <limit>`. The scalar-times-vector form
          # silently returns nothing in MetricsQL - no samples and no rule
          # evaluation error, so vmalert reports the rule healthy while it can
          # never fire. Measured against this TSDB: the `0.9 * on(...) group_left`
          # side evaluates to 0 series, the division form to 3.
          #
          # Two clauses, both load-bearing:
          #   * projection > 0.9 - is it heading for the limit?
          #   * current > 0.6    - is it already substantial?
          # The second is not decoration: after any restart the 1h linear fit spans
          # the startup ramp and extrapolates absurdly (a freshly restarted
          # vmsingle projected 28GB against its 6Gi limit). Requiring more than
          # half the limit already in use removes that noise and still leaves hours
          # of warning on a real leak.
          #
          # `cluster` is part of the join: dev and infra share this TSDB, so
          # matching only on namespace/pod/container could pair a dev container
          # with an unrelated infra limit that happens to share its name.
          # `group_left` is needed because cadvisor keeps one series per container
          # id, so a restarted container matches its limit more than once.
          expr = "(predict_linear(container_memory_working_set_bytes{container!=\"\",container!=\"POD\"}[1h], 4*3600) / on (cluster, namespace, pod, container) group_left kube_pod_container_resource_limits{resource=\"memory\"} > 0.9) and (container_memory_working_set_bytes{container!=\"\",container!=\"POD\"} / on (cluster, namespace, pod, container) group_left kube_pod_container_resource_limits{resource=\"memory\"} > 0.6)"
          for  = "15m"
          labels = {
            severity = "warning"
          }
          annotations = {
            summary     = "Container {{ $labels.namespace }}/{{ $labels.pod }} ({{ $labels.container }}) will reach its memory limit within ~4h"
            description = "Working set is trending toward the limit. Either the growth is real or the limit is too tight."
          }
        },
        {
          alert = "NamespaceCPUStepChange"
          # Same-time-last-week comparison. A step change in the CPU a namespace
          # consumes is the cheapest "something just changed" signal available, and
          # it needs no per-service knowledge or extra instrumentation.
          #
          # `offset 1w` needs a week of history; until then the right-hand side is
          # empty and the rule stays silent - worth checking in vmui on a fresh
          # cluster. The 0.1-core floor stops 0.01 -> 0.05 from alerting.
          expr = "(${local.namespace_cpu_cores} > 1.5 * ${local.namespace_cpu_cores_last_week}) and ${local.namespace_cpu_cores} > 0.1"
          for  = "30m"
          labels = {
            severity = "warning"
          }
          annotations = {
            summary     = "Namespace {{ $labels.namespace }} uses {{ printf \"%.2f\" $value }} cores vs the same time last week"
            description = "Cluster {{ $labels.cluster }}: a 1.5x step change. Could be legitimate load or a runaway loop."
          }
        },
      ] : rule if !(var.mimir_enabled && rule.alert == "NodeCPUOutlier")
    ]
  }

  # ---------------------------------------------------------------------------
  # Cluster autoscaler
  #
  # The autoscaler pod is scraped via the prometheus.io annotations in
  # modules/cluster_addons, so these use metrics prefixed cluster_autoscaler_.
  # failed_scale_ups_total covers cloud API errors and nodes that fail to boot;
  # unschedulable_pods_count staying above zero covers hitting the pool max (or
  # a scale-up that never completes), where no failed_scale_up is recorded.
  # ---------------------------------------------------------------------------

  cluster_autoscaler_group = {
    name = "cluster-autoscaler"

    rules = [
      {
        alert = "ClusterAutoscalerScaleUpFailed"
        expr  = "increase(cluster_autoscaler_failed_scale_ups_total[15m]) > 0"
        for   = "5m"
        labels = {
          severity = "critical"
        }
        annotations = {
          summary     = "Cluster {{ $labels.cluster }} autoscaler could not scale up ({{ $labels.reason }})"
          description = "Cluster autoscaler recorded failed scale-up operations in the last 15 minutes. Pods needing new nodes may remain unschedulable."
        }
      },
      {
        alert = "ClusterAutoscalerUnschedulablePods"
        expr  = "max by (cluster) (cluster_autoscaler_unschedulable_pods_count{type=\"unschedulable\"}) > 0"
        for   = "15m"
        labels = {
          severity = "warning"
        }
        annotations = {
          summary     = "Cluster {{ $labels.cluster }} has pods that remain unschedulable"
          description = "Pods have been unschedulable for 15 minutes. The autoscaler may be at the node-group maximum, out of quota, or unable to scale up."
        }
      },
    ]
  }
}
