###############################################################################
# Network isolation for the observability namespace
#
# Disabled by default so the module remains usable on clusters without a
# NetworkPolicy-enforcing CNI. When enabled, ingress and egress default-deny
# apply to every pod in the namespace, with explicit allowances for:
#   - traffic within the namespace
#   - the Tailscale operator namespace (Grafana/TSDB tailnet exposure)
#   - DNS
#   - public HTTPS (S3/Wasabi, Slack, Grafana plugin downloads)
#   - vmagent's scraping of pods and kubelet/node endpoints across the cluster
###############################################################################

resource "kubernetes_network_policy_v1" "default_deny" {
  count    = var.network_policies_enabled ? 1 : 0
  provider = kubernetes.cluster

  metadata {
    name      = "observability-default-deny"
    namespace = local.namespace
  }

  spec {
    pod_selector {}
    policy_types = ["Ingress", "Egress"]
  }

  depends_on = [kubernetes_namespace_v1.observability]
}

resource "kubernetes_network_policy_v1" "allow" {
  count    = var.network_policies_enabled ? 1 : 0
  provider = kubernetes.cluster

  metadata {
    name      = "observability-allow"
    namespace = local.namespace
  }

  spec {
    pod_selector {}
    policy_types = ["Ingress", "Egress"]

    # Pods in this namespace may talk to each other (Grafana/TSDB/vmalert/
    # Alertmanager/vmagent/exporters/Mimir components).
    ingress {
      from {
        pod_selector {}
      }
    }

    # The Tailscale operator proxy pods forward tailnet traffic to Grafana and
    # the TSDB. Tailnet identity/ACLs still control who can reach the proxy.
    ingress {
      from {
        namespace_selector {
          match_labels = {
            "kubernetes.io/metadata.name" = var.network_policy_tailscale_namespace
          }
        }
      }
    }

    egress {
      to {
        pod_selector {}
      }
    }

    # Resolve Wasabi/Slack/Kubernetes service names.
    egress {
      to {
        namespace_selector {
          match_labels = {
            "kubernetes.io/metadata.name" = "kube-system"
          }
        }
        pod_selector {
          match_labels = {
            "k8s-app" = "kube-dns"
          }
        }
      }

      ports {
        protocol = "UDP"
        port     = "53"
      }
      ports {
        protocol = "TCP"
        port     = "53"
      }
    }

    # HTTPS to Wasabi/S3, Slack, and the Kubernetes API service.
    egress {
      ports {
        protocol = "TCP"
        port     = "443"
      }
    }

    # The in-cluster kubernetes Service DNATs to the control-plane endpoint on
    # 6443 in clusters such as VKE (the port vmagent's API server job shows as
    # 10.8.96.3:6443). Allow that explicitly for Grafana's dashboard sidecar,
    # kube-state-metrics and any other component that talks to the API server.
    dynamic "egress" {
      for_each = toset(var.network_policy_internal_cidrs)
      content {
        to {
          ip_block {
            cidr = egress.value
          }
        }
        ports {
          protocol = "TCP"
          port     = "6443"
        }
      }
    }
  }

  depends_on = [kubernetes_namespace_v1.observability]
}

# vmagent scrapes pods in every namespace plus kubelets on the node network.
# The default-deny policy blocks that unless the destinations are allowed
# explicitly. Keep this separate from the general policy so other components
# cannot reach arbitrary internal endpoints.
resource "kubernetes_network_policy_v1" "vmagent_egress" {
  count    = var.network_policies_enabled ? 1 : 0
  provider = kubernetes.cluster

  metadata {
    name      = "observability-vmagent-egress"
    namespace = local.namespace
  }

  spec {
    pod_selector {
      match_labels = {
        "app.kubernetes.io/name" = "victoria-metrics-agent"
      }
    }
    policy_types = ["Egress"]

    # Pod scrape targets in every namespace, including clusters whose pod CIDR
    # is not in the internal CIDR list below.
    egress {
      to {
        namespace_selector {}
      }
    }

    # Node/kubelet endpoints and other in-cluster infrastructure. CIDRs are
    # configurable because providers choose their own node network.
    dynamic "egress" {
      for_each = toset(var.network_policy_internal_cidrs)
      content {
        to {
          ip_block {
            cidr = egress.value
          }
        }
      }
    }
  }

  depends_on = [kubernetes_namespace_v1.observability]
}
