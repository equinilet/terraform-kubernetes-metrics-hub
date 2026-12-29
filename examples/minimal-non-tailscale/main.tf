terraform {
  required_version = ">= 1.6"

  required_providers {
    helm = {
      source  = "hashicorp/helm"
      version = "~> 3.2"
    }
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 3.2"
    }
  }
}

provider "helm" {
  kubernetes = {
    config_path = var.kubeconfig_path
  }
}

provider "kubernetes" {
  config_path = var.kubeconfig_path
}

variable "kubeconfig_path" {
  type    = string
  default = "~/.kube/config"
}

module "metrics_hub" {
  source = "../.."

  providers = {
    helm.cluster       = helm
    kubernetes.cluster = kubernetes
  }

  storage_class          = var.storage_class
  cluster_name           = var.cluster_name
  grafana_admin_password = var.grafana_admin_password
  tailscale_expose       = false
  grafana_external_url   = var.grafana_external_url
}
