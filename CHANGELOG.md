# Changelog

All notable changes to this module are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and this project uses
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.1.0] - 2026-12-29

### Added

- Standalone `kubernetes_metrics_hub` Terraform module with provider aliases
  `helm.cluster` and `kubernetes.cluster`.
- VictoriaMetrics `vmsingle` backend on a Terraform-managed ReadWriteOnce PVC.
- Optional Grafana Mimir backend with S3-compatible object storage, distinct
  blocks/ruler/Alertmanager prefixes in one bucket, and static or AWS SDK
  credentials.
- vmagent scrape jobs for the Kubernetes API server, nodes, cAdvisor,
  kube-state-metrics, node-exporter and CoreDNS.
- Grafana with provisioned dashboards, including an `additional_dashboards`
  input for caller-supplied integration dashboards.
- Alertmanager and vmalert with cluster-health, pipeline-health, anomaly,
  application and cluster-autoscaler rule groups.
- Optional Tailscale HTTPS Ingress exposure for Grafana and the TSDB.
- Default-deny NetworkPolicies with explicit allowances for in-namespace
  traffic, Tailscale, DNS, HTTPS, the Kubernetes API server and vmagent.
- Cardinality governance controls for Mimir and vmsingle.
- Committed `dev`, `stg` and `prod` non-secret environment profiles.
- Example configurations for minimal non-Tailscale, Tailscale and Wasabi-backed
  Mimir deployments.
- Commit hooks, pre-commit configuration, PR template and CI validation.
- Third-party dashboard attribution and Apache-2.0 license copy.

### Changed

- Cost-exporter dashboard is now supplied by the calling stack through
  `additional_dashboards`, rather than shipped inside this module.
