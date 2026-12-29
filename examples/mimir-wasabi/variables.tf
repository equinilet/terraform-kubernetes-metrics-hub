variable "storage_class" {
  type        = string
  description = "StorageClass for local Grafana, Alertmanager and Mimir PVCs."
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

variable "mimir_s3_blocks_bucket" {
  type        = string
  description = "Existing Wasabi/S3 bucket for Mimir blocks."
}

variable "mimir_s3_ruler_bucket" {
  type        = string
  description = "Existing Wasabi/S3 bucket for Mimir ruler and Alertmanager state."
}

variable "mimir_s3_alertmanager_bucket" {
  type        = string
  default     = null
  description = "Optional separate Alertmanager state bucket; defaults to the ruler bucket."
}

variable "mimir_s3_endpoint" {
  type        = string
  description = "S3-compatible endpoint, for example s3.eu-central-1.wasabisys.com."
}

variable "mimir_s3_region" {
  type        = string
  description = "S3 region used for request signing."
}

variable "mimir_s3_access_key_id" {
  type        = string
  sensitive   = true
  description = "S3 access key ID."
}

variable "mimir_s3_secret_access_key" {
  type        = string
  sensitive   = true
  description = "S3 secret access key."
}
