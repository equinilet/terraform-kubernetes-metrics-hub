variable "storage_class" {
  type        = string
  description = "StorageClass for the TSDB, Grafana and Alertmanager volumes."
}

variable "cluster_name" {
  type        = string
  description = "Value of the cluster label attached to every metric."
}

variable "grafana_admin_password" {
  type        = string
  sensitive   = true
  description = "Grafana admin password."
}

variable "grafana_external_url" {
  type        = string
  default     = null
  description = "Optional URL used in alert notification text."
}
