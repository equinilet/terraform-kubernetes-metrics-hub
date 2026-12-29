###############################################################################
# Optional Grafana Mimir TSDB with S3-compatible object storage
#
# When mimir_enabled is true, this replaces vmsingle as the hub's TSDB. Mimir
# stores blocks, ruler state and Alertmanager state in S3-compatible object
# storage (Wasabi, AWS S3, or any S3-compatible provider).
#
# The chart's bundled MinIO, Kafka/ingest-storage and Mimir-side
# ruler/Alertmanager are disabled: the module already provides vmagent,
# vmalert and Alertmanager, and the caller supplies the object store.
# The distributed chart is still used for its tested Mimir component
# configuration, but every component is pinned to a small single-replica
# footprint.
###############################################################################

locals {
  mimir_s3_access_key_configured = nonsensitive(var.mimir_s3_access_key_id != null)
  mimir_s3_secret_key_configured = nonsensitive(var.mimir_s3_secret_access_key != null)
  mimir_s3_static_credentials_configured = (
    local.mimir_s3_access_key_configured &&
    local.mimir_s3_secret_key_configured
  )
  mimir_s3_credentials_configured = (
    local.mimir_s3_access_key_configured ||
    local.mimir_s3_secret_key_configured
  )

  # Mimir's S3 config expects hostname[:port] without a scheme. Accept a full
  # URL from callers and normalize it.
  mimir_s3_endpoint = var.mimir_s3_endpoint == null ? null : trimsuffix(
    trimprefix(trimprefix(var.mimir_s3_endpoint, "https://"), "http://"),
    "/",
  )

  mimir_s3_common_config = merge(
    local.mimir_s3_endpoint != null ? { endpoint = local.mimir_s3_endpoint } : {},
    var.mimir_s3_region != null ? { region = var.mimir_s3_region } : {},
    local.mimir_s3_static_credentials_configured ? {
      access_key_id     = "$${MIMIR_S3_ACCESS_KEY_ID}"
      secret_access_key = "$${MIMIR_S3_SECRET_ACCESS_KEY}"
    } : {},
    var.mimir_s3_native_aws_auth_enabled ? { native_aws_auth_enabled = true } : {},
    var.mimir_s3_insecure ? { insecure = true } : {},
    var.mimir_s3_tls_insecure_skip_verify ? { http = { insecure_skip_verify = true } } : {},
    var.mimir_s3_bucket_lookup_type != "auto" ? { bucket_lookup_type = var.mimir_s3_bucket_lookup_type } : {},
    var.mimir_s3_storage_class != null ? { storage_class = var.mimir_s3_storage_class } : {},
    var.mimir_s3_extra_config,
  )

  mimir_s3_blocks_config = merge(
    local.mimir_s3_common_config,
    {
      bucket_name = var.mimir_s3_blocks_bucket != null ? var.mimir_s3_blocks_bucket : ""
    },
  )

  mimir_s3_ruler_config = merge(
    local.mimir_s3_common_config,
    {
      bucket_name = var.mimir_s3_ruler_bucket != null ? var.mimir_s3_ruler_bucket : ""
    },
  )

  mimir_s3_alertmanager_config = merge(
    local.mimir_s3_common_config,
    {
      bucket_name = var.mimir_s3_alertmanager_bucket != null ? var.mimir_s3_alertmanager_bucket : (
        var.mimir_s3_ruler_bucket != null ? var.mimir_s3_ruler_bucket : ""
      )
    },
  )

  mimir_s3_secret_name = "mimir-s3-credentials"

  mimir_s3_secret_data = merge(
    local.mimir_s3_access_key_configured ? {
      MIMIR_S3_ACCESS_KEY_ID = var.mimir_s3_access_key_id
    } : {},
    local.mimir_s3_secret_key_configured ? {
      MIMIR_S3_SECRET_ACCESS_KEY = var.mimir_s3_secret_access_key
    } : {},
  )

  mimir_placement = {
    nodeSelector = var.node_selector
    tolerations  = var.tolerations
  }

  mimir_component_values = {
    minio = {
      enabled = false
    }
    kafka = {
      enabled = false
    }
    rollout_operator = merge(local.mimir_placement, {
      enabled = false
    })
    alertmanager = {
      enabled = false
    }
    ruler = {
      enabled = false
    }
    overrides_exporter = {
      enabled = false
    }
    memcachedExporter = {
      enabled = false
    }
    continuous_test = {
      enabled = false
    }
    distributor = merge(local.mimir_placement, {
      replicas = 1
    })
    ingester = merge(local.mimir_placement, {
      replicas = 1
      zoneAwareReplication = {
        enabled = false
      }
      persistentVolume = {
        enabled      = true
        size         = var.mimir_storage_size
        storageClass = var.storage_class
      }
    })
    querier = merge(local.mimir_placement, {
      replicas = 1
    })
    query_frontend = merge(local.mimir_placement, {
      replicas = 1
    })
    query_scheduler = merge(local.mimir_placement, {
      replicas = 1
    })
    compactor = merge(local.mimir_placement, {
      replicas = 1
      persistentVolume = {
        enabled      = true
        size         = var.mimir_storage_size
        storageClass = var.storage_class
      }
    })
    store_gateway = merge(local.mimir_placement, {
      replicas = 1
      zoneAwareReplication = {
        enabled = false
      }
      persistentVolume = {
        enabled      = true
        size         = var.mimir_storage_size
        storageClass = var.storage_class
      }
    })
    gateway = merge(local.mimir_placement, {
      replicas = 1
      service = {
        type = "ClusterIP"
      }
      nginx = {
        config = {
          # vmalert persists ALERTS/ALERTS_FOR_STATE using the VictoriaMetrics
          # /api/v1/write convention. Mimir's distributor accepts Prometheus
          # remote write at /api/v1/push, so expose an alias on the gateway.
          serverSnippet = <<-EOT
            location = /api/v1/write {
              set $distributor mimir-distributor-headless.${local.namespace}.svc.cluster.local.;
              proxy_pass http://$distributor:8080/api/v1/push;
              proxy_set_header X-Scope-OrgID $ensured_x_scope_orgid;
            }
          EOT
        }
      }
    })
  }

  mimir_values = merge(
    local.mimir_component_values,
    {
      global = {
        extraEnvFrom = local.mimir_s3_credentials_configured ? [
          {
            secretRef = {
              name = local.mimir_s3_secret_name
            }
          },
        ] : []
      }

      mimir = {
        structuredConfig = {
          ingest_storage = {
            enabled = false
          }
          ingester = {
            push_grpc_method_enabled = true
            ring = {
              replication_factor = 1
            }
          }
          limits = {
            max_global_series_per_user   = var.mimir_max_global_series_per_user
            max_global_series_per_metric = var.mimir_max_global_series_per_metric
            max_label_names_per_series   = var.mimir_max_label_names_per_series
            max_label_value_length       = var.mimir_max_label_value_length
            max_label_name_length        = var.mimir_max_label_name_length
            drop_labels                  = var.metric_drop_labels
            ingestion_rate               = var.mimir_ingestion_rate
            ingestion_burst_size         = var.mimir_ingestion_burst_size
          }
          store_gateway = {
            sharding_ring = {
              replication_factor = 1
            }
          }
          blocks_storage = {
            backend        = "s3"
            storage_prefix = var.mimir_s3_blocks_prefix
            s3             = local.mimir_s3_blocks_config
          }
          ruler_storage = {
            backend        = "s3"
            storage_prefix = var.mimir_s3_ruler_prefix
            s3             = local.mimir_s3_ruler_config
          }
          alertmanager_storage = {
            backend        = "s3"
            storage_prefix = var.mimir_s3_alertmanager_prefix
            s3             = local.mimir_s3_alertmanager_config
          }
        }
      }
    },
    var.mimir_extra_values,
  )
}

resource "kubernetes_secret_v1" "mimir_s3" {
  count    = var.mimir_enabled && local.mimir_s3_credentials_configured ? 1 : 0
  provider = kubernetes.cluster

  metadata {
    name      = local.mimir_s3_secret_name
    namespace = local.namespace
  }

  type = "Opaque"

  data = local.mimir_s3_secret_data
}

resource "helm_release" "mimir" {
  provider = helm.cluster
  count    = var.mimir_enabled ? 1 : 0

  name       = "mimir"
  repository = "https://grafana.github.io/helm-charts"
  chart      = "mimir-distributed"
  version    = "6.2.3"

  namespace = local.namespace
  timeout   = var.helm_timeout

  values = [yamlencode(local.mimir_values)]

  depends_on = [kubernetes_secret_v1.mimir_s3]

  lifecycle {
    precondition {
      condition = nonsensitive(
        (var.mimir_s3_access_key_id != null) == (var.mimir_s3_secret_access_key != null)
      )
      error_message = "Set both mimir_s3_access_key_id and mimir_s3_secret_access_key, or neither to use AWS IAM/default credentials."
    }

    precondition {
      condition     = var.mimir_s3_blocks_bucket != null && length(trimspace(var.mimir_s3_blocks_bucket)) > 0
      error_message = "mimir_s3_blocks_bucket is required when mimir_enabled is true."
    }

    precondition {
      condition     = var.mimir_s3_ruler_bucket != null && length(trimspace(var.mimir_s3_ruler_bucket)) > 0
      error_message = "mimir_s3_ruler_bucket is required when mimir_enabled is true."
    }

    precondition {
      condition     = var.mimir_s3_region != null && length(trimspace(var.mimir_s3_region)) > 0
      error_message = "mimir_s3_region is required when mimir_enabled is true."
    }
  }
}

# Dedicated Service for the Mimir gateway. The chart's own gateway Service is
# also ClusterIP; this one mirrors the vmsingle exposure pattern so switching
# Tailscale on/off works the same way for both TSDB backends and avoids a cloud
# load balancer racing the Tailscale operator.
resource "kubernetes_service_v1" "mimir" {
  count    = var.mimir_enabled ? 1 : 0
  provider = kubernetes.cluster

  metadata {
    name      = local.mimir_service
    namespace = local.namespace
  }

  spec {
    type = "ClusterIP"

    selector = {
      "app.kubernetes.io/name"      = "mimir"
      "app.kubernetes.io/instance"  = "mimir"
      "app.kubernetes.io/component" = "gateway"
    }

    port {
      name        = "http"
      port        = local.mimir_port
      target_port = 8080
      protocol    = "TCP"
    }
  }

  depends_on = [helm_release.mimir]
}
