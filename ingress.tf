###############################################################################
# Grafana on the tailnet, over HTTPS
#
# A Tailscale Ingress rather than the `tailscale.com/expose` Service annotation.
# Service expose is raw TCP forwarding with no TLS: Grafana ends up on plain
# http:// port 80 with nothing listening on 443, so the https:// URL simply does
# not resolve to anything.
#
# The Ingress proxy terminates HTTPS using a certificate Tailscale provisions
# for the hostname, giving the expected https://observability-grafana.<tailnet>.
#
# The host is the *short* name; the operator appends the tailnet's MagicDNS
# domain. Listing the same name in `tls.hosts` is what asks Tailscale to issue a
# certificate for it.
###############################################################################

resource "kubernetes_ingress_v1" "grafana" {
  count = var.tailscale_expose ? 1 : 0

  provider = kubernetes.cluster

  metadata {
    name      = "grafana"
    namespace = local.namespace
  }

  spec {
    ingress_class_name = "tailscale"

    tls {
      hosts = [local.grafana_tailnet_host]
    }

    rule {
      host = local.grafana_tailnet_host

      http {
        path {
          path      = "/"
          path_type = "Prefix"

          backend {
            service {
              name = "grafana"

              port {
                number = local.grafana_port
              }
            }
          }
        }
      }
    }
  }

  depends_on = [helm_release.grafana]
}


###############################################################################
# TSDB on the tailnet, over HTTPS
#
# The TSDB Service is deliberately ClusterIP-only; it is not exposed with
# `tailscale.com/expose`, which is raw TCP forwarding with no TLS. A Tailscale
# Ingress terminates HTTPS using a certificate issued for the MagicDNS name and
# proxies to the TSDB Service, so remote-write clients can verify real TLS.
###############################################################################

resource "kubernetes_ingress_v1" "tsdb" {
  count = var.tailscale_expose ? 1 : 0

  provider = kubernetes.cluster

  metadata {
    name      = local.tsdb_exposed_service
    namespace = local.namespace
  }

  spec {
    ingress_class_name = "tailscale"

    tls {
      hosts = [local.tsdb_tailnet_host]
    }

    rule {
      host = local.tsdb_tailnet_host

      http {
        path {
          path      = "/"
          path_type = "Prefix"

          backend {
            service {
              name = local.tsdb_exposed_service

              port {
                number = local.tsdb_exposed_port
              }
            }
          }
        }
      }
    }
  }

  depends_on = [
    helm_release.mimir,
    helm_release.vmsingle,
    kubernetes_service_v1.mimir,
    kubernetes_service_v1.vmsingle,
  ]
}
