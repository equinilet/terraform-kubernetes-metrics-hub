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

  mimir_enabled = true

  mimir_s3_blocks_bucket       = var.mimir_s3_blocks_bucket
  mimir_s3_ruler_bucket        = var.mimir_s3_ruler_bucket
  mimir_s3_alertmanager_bucket = var.mimir_s3_alertmanager_bucket
  mimir_s3_endpoint            = var.mimir_s3_endpoint
  mimir_s3_region              = var.mimir_s3_region
  mimir_s3_access_key_id       = var.mimir_s3_access_key_id
  mimir_s3_secret_access_key   = var.mimir_s3_secret_access_key
}
