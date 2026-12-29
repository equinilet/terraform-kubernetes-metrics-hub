mock_provider "helm" {
  alias = "cluster"
}

mock_provider "kubernetes" {
  alias = "cluster"
}

variables {
  storage_class          = "standard"
  cluster_name           = "test-cluster"
  grafana_admin_password = "test-password"
}

run "vmsingle_defaults" {
  command = plan

  assert {
    condition     = output.tsdb_backend == "victoriametrics"
    error_message = "vmsingle should be the default TSDB backend"
  }

  assert {
    condition     = output.tsdb_service == "vmsingle-victoria-metrics-single-server"
    error_message = "unexpected default TSDB Service"
  }

  assert {
    condition     = length(kubernetes_persistent_volume_claim_v1.vmsingle) == 1
    error_message = "the vmsingle PVC should be managed when vmsingle is active"
  }

  assert {
    condition     = length(kubernetes_config_map_v1.dashboards) == 6
    error_message = "the six core dashboards should be provisioned by default"
  }

  assert {
    condition     = length(kubernetes_network_policy_v1.default_deny) == 0
    error_message = "network policies should be disabled by default"
  }

  assert {
    condition     = output.remote_write_url_tailnet == null
    error_message = "the tailnet remote-write URL should be null without Tailscale"
  }
}

run "mimir_tailscale" {
  command = plan

  variables {
    mimir_enabled              = true
    mimir_s3_blocks_bucket     = "test-mimir"
    mimir_s3_ruler_bucket      = "test-mimir"
    mimir_s3_region            = "eu-central-1"
    mimir_s3_access_key_id     = "test-access-key"
    mimir_s3_secret_access_key = "test-secret-key"
    tailscale_expose           = true
    tailnet_domain             = "example.ts.net"
  }

  assert {
    condition     = output.tsdb_backend == "mimir"
    error_message = "Mimir should become the active TSDB backend"
  }

  assert {
    condition     = output.tsdb_service == "mimir"
    error_message = "Mimir should expose the TSDB under its dedicated Service"
  }

  assert {
    condition     = length(kubernetes_persistent_volume_claim_v1.vmsingle) == 0
    error_message = "the vmsingle PVC should not exist while Mimir is active"
  }

  assert {
    condition     = length(kubernetes_service_v1.mimir) == 1
    error_message = "the dedicated Mimir Service should be created"
  }

  assert {
    condition     = length(kubernetes_ingress_v1.grafana) == 1 && length(kubernetes_ingress_v1.tsdb) == 1
    error_message = "Tailscale Ingress resources should be created for Grafana and the TSDB"
  }

  assert {
    condition     = output.remote_write_url_tailnet == "https://observability-mimir.example.ts.net/api/v1/push"
    error_message = "unexpected Mimir tailnet remote-write URL"
  }

  assert {
    condition     = output.tsdb_query_url_in_cluster == "http://mimir.observability.svc.cluster.local:80/prometheus"
    error_message = "unexpected Mimir in-cluster query URL"
  }
}

run "vmsingle_tailscale" {
  command = plan

  variables {
    tailscale_expose = true
    tailnet_domain   = "example.ts.net"
  }

  assert {
    condition     = output.remote_write_url_tailnet == "https://observability-vmsingle.example.ts.net/api/v1/write"
    error_message = "unexpected vmsingle tailnet remote-write URL"
  }

  assert {
    condition     = output.grafana_tailnet_hostname == "observability-grafana.example.ts.net"
    error_message = "unexpected Grafana tailnet hostname"
  }
}

run "network_policies" {
  command = plan

  variables {
    network_policies_enabled = true
  }

  assert {
    condition     = length(kubernetes_network_policy_v1.default_deny) == 1
    error_message = "default-deny policy should be created"
  }

  assert {
    condition     = length(kubernetes_network_policy_v1.allow) == 1
    error_message = "allow policy should be created"
  }

  assert {
    condition     = length(kubernetes_network_policy_v1.vmagent_egress) == 1
    error_message = "vmagent egress policy should be created"
  }
}

run "additional_dashboards" {
  command = plan

  variables {
    additional_dashboards = {
      "extra.json" = "{\"title\":\"Extra dashboard\"}"
    }
  }

  assert {
    condition     = length(kubernetes_config_map_v1.dashboards) == 7
    error_message = "additional dashboards should be added to the built-in set"
  }

  assert {
    condition     = kubernetes_config_map_v1.dashboards["extra.json"].data["extra.json"] == "{\"title\":\"Extra dashboard\"}"
    error_message = "additional dashboard JSON should be stored in its ConfigMap"
  }
}

run "invalid_dashboard_filename" {
  command = plan

  variables {
    additional_dashboards = {
      "Invalid Name.json" = "{}"
    }
  }

  expect_failures = [var.additional_dashboards]
}
