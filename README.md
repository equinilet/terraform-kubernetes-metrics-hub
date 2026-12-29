# kubernetes_metrics_hub

Central metrics hub for a Kubernetes cluster: a metrics TSDB, Grafana, an
in-cluster scraper, Alertmanager-backed alerting and alert rules.

The default TSDB is VictoriaMetrics `vmsingle` on a block-storage PVC. An
optional Grafana Mimir backend stores blocks in S3-compatible object storage
(Wasabi, AWS S3, or another S3-compatible provider).

Tailscale is **optional**. The module defaults to no Tailscale exposure; enable
it only when the Tailscale Kubernetes operator is installed in the target
cluster.

## TSDB backends

| Backend | Storage | When to use |
|---|---|---|
| **VictoriaMetrics `vmsingle`** (default) | Local block-storage PVC | Simple single-cluster deployment, low RAM per series, no object storage |
| **Mimir** (`mimir_enabled = true`) | S3-compatible object storage | Durable long-term storage outside the cluster, larger scale, or when object storage is already available |

Both backends expose PromQL-compatible query APIs, so Grafana uses the standard
Prometheus datasource. With Mimir enabled, `vmsingle` is not deployed; vmagent,
Grafana and vmalert all point at the Mimir gateway.

The `vmsingle` data PVC is managed by Terraform rather than by the chart, so it
is removed when `mimir_enabled = true` instead of being left behind by Helm. If
you switch back to VictoriaMetrics, the module creates a fresh PVC.

## What gets deployed

| Component | Chart | Purpose |
|---|---|---|
| `vmsingle` | `victoria-metrics-single` 0.48.0 | TSDB + query API on a PVC |
| `vmagent` | `victoria-metrics-agent` 0.49.0 | Scrapes the cluster and writes to the active TSDB |
| `grafana` | `grafana-community/grafana` 13.2.7 | Dashboards, with the Prometheus-compatible TSDB datasource provisioned |
| `vmalert` | `victoria-metrics-alert` 0.50.0 | Evaluates alert rules and runs Alertmanager |
| `node-exporter` | `prometheus-node-exporter` 4.59.0 | Node CPU / memory / filesystem / network |
| `kube-state-metrics` | `kube-state-metrics` 8.6.0 | `kube_*` object-state metrics |
| `mimir` (optional) | `mimir-distributed` 6.2.3 | S3-backed TSDB when `mimir_enabled = true`; replaces `vmsingle` |

> `grafana/grafana` is deliberately not used: it is marked `deprecated: true`.
> `grafana-community/grafana` is the maintained successor and is value-compatible.

## Prerequisites

The caller must provide configured providers through these aliases:

- `helm.cluster`
- `kubernetes.cluster`

Required inputs:

- `storage_class` — must support ReadWriteOnce block storage and the volume
  sizes you configure. Still required with Mimir because Grafana, Alertmanager
  and Mimir's ingester/compactor/store-gateway use local PVCs.
- `cluster_name` — value of the `cluster` label attached to every metric.
- `grafana_admin_password`

For Mimir (`mimir_enabled = true`), also provide:
- S3-compatible object storage buckets (created outside this module)
- `mimir_s3_blocks_bucket` and `mimir_s3_ruler_bucket` (required)
- `mimir_s3_region` (required)
- `mimir_s3_endpoint` for Wasabi or another non-AWS provider
- credentials, or enable AWS IAM/default credential lookup
- Kubernetes >= 1.32 for the pinned `mimir-distributed` chart

The module creates the namespace by default. Set `create_namespace = false` when
the namespace already exists or is managed elsewhere.

## Terraform version matrix

The module declares `terraform { required_version = ">= 1.6" }` in `main.tf`.
The current CI run uses Terraform `1.16.6`.

| Terraform version | Status |
|---|---|
| `1.16.6` | Tested in CI |
| `>= 1.6` and `< 1.16.6` | Allowed by the version constraint; not currently tested in CI |
| `> 1.16.6` | Not yet tested |

When validating a newer Terraform release, update this table with the tested
version and result. Native tests use mocked provider aliases and require no
cluster credentials.

## Tailscale exposure

When `tailscale_expose = true`:

- The TSDB is exposed through a Tailscale `Ingress`, which terminates HTTPS and
  keeps its Service `ClusterIP`.
- Grafana is exposed through a Tailscale `Ingress`, which terminates HTTPS.
- `tailnet_domain` must be set to the tailnet MagicDNS domain.
- The Tailscale operator and its CRDs/ingress class must already exist in the
  cluster.

When `tailscale_expose = false` (the default):

- The TSDB Service remains `ClusterIP`.
- No Tailscale annotations, `loadBalancerClass`, or Ingress resources are
  created.
- Grafana is reachable in-cluster or with `kubectl port-forward`; expose it with
  your own Ingress/LoadBalancer if external access is needed.
- `remote_write_url_tailnet` and `grafana_tailnet_hostname` are `null`.
- Set `grafana_external_url` if alert notification text should link to your
  Grafana URL.

The in-cluster Services also work over any network path that reaches them,
including site-to-site VPNs, private links, or a service-mesh gateway.

See [examples/](examples/) for minimal non-Tailscale, Tailscale and Wasabi-backed Mimir example configurations.

Short-name starting profiles for `dev`, `stg` and `prod` live in
[profiles/](profiles/). They contain non-secret environment values only; see
[profiles/README.md](profiles/README.md).

## Cardinality governance

The module exposes per-environment cardinality controls; the committed profiles
set starting values:

- `metric_drop_labels` — label names dropped for every series. With Mimir these
  are Mimir `limits.drop_labels`; with vmsingle they are applied as a
  `labeldrop` rule on every built-in vmagent scrape job. The committed profiles
  drop high-churn identifiers such as `uid`, `id`, `name`,
  `pod_template_hash`, `controller_revision_hash`, `pod_template_generation`,
  `helm_sh_chart`, `topology_kubernetes_io_region` and
  `app_kubernetes_io_version`.
- Mimir: `mimir_max_global_series_per_user`,
  `mimir_max_global_series_per_metric`, `mimir_max_label_names_per_series`,
  `mimir_max_label_value_length` and `mimir_max_label_name_length`.
- vmsingle: `vmsingle_max_hourly_series`, `vmsingle_max_daily_series` and
  `vmsingle_max_labels_per_timeseries`.

The profile values are starting points: dev uses vmsingle limits, while stg and
prod use Mimir's per-tenant/per-metric limits plus label limits. Dropping a
label changes series identity for new samples; already-stored historical
series with that label remain until they age out or are compacted, so expect a
temporary overlap in series counts after changing the drop list.

## Security hardening

When `network_policies_enabled = true`, the module creates default-deny ingress
and egress NetworkPolicies for the namespace, with explicit allowances for
in-namespace traffic, the Tailscale operator namespace, DNS, public HTTPS, the
Kubernetes API server port (6443) and vmagent's scrape destinations. The
internal CIDRs used by vmagent are configurable through
`network_policy_internal_cidrs`. The policies require a CNI that enforces
NetworkPolicy (Calico/Cilium).

When `tailscale_expose` is enabled, Grafana and the TSDB are exposed through
Tailscale Ingress over HTTPS, not the raw TCP `tailscale.com/expose` Service
annotation. `remote_write_url_tailnet` is therefore an `https://` URL and
remote-write clients verify the Tailscale certificate. The companion
`kubernetes_metrics_shipper` module's egress proxy sets `tlsServerName` so
certificate validation uses the Tailscale MagicDNS hostname while traffic goes
through the in-cluster egress Service.

Internal vmagent scrape jobs trust the service-account CA for the Kubernetes API
server, kubelets and cAdvisor. The Grafana dashboard sidecar disables only
Python's strict X.509 validation flag for VKE's legacy CA shape; normal
certificate verification remains enabled. S3 TLS verification is on by default
and should stay on (`mimir_s3_insecure = false`,
`mimir_s3_tls_insecure_skip_verify = false`).

## Usage — no Tailscale

The usage snippets use the published Terraform Registry address. For a local
sibling checkout, use `source = "../terraform-kubernetes-metrics-hub"` and omit
`version`; for a Git ref, use a tagged `git::` URL for this repository.

```hcl
module "metrics_hub" {
  source  = "equinilet/metrics-hub/kubernetes"
  version = "0.1.0"

  providers = {
    helm.cluster       = helm
    kubernetes.cluster = kubernetes
  }

  storage_class          = "standard"
  cluster_name           = "my-cluster"
  grafana_admin_password = var.grafana_admin_password

  # Defaults already disable Tailscale; shown for clarity.
  tailscale_expose = false
}
```

## Usage — Tailscale

```hcl
module "metrics_hub" {
  source  = "equinilet/metrics-hub/kubernetes"
  version = "0.1.0"

  providers = {
    helm.cluster       = helm
    kubernetes.cluster = kubernetes
  }

  storage_class          = "standard"
  cluster_name           = "my-cluster"
  grafana_admin_password = var.grafana_admin_password

  tailscale_expose = true
  tailnet_domain   = "example-tailnet.ts.net"
}
```

Another cluster's `kubernetes_metrics_shipper` can then use the
`remote_write_url_tailnet` output.

## Optional Mimir backend with S3-compatible object storage

Set `mimir_enabled = true` to replace `vmsingle` with Grafana Mimir. The module
disables the chart's bundled MinIO, Kafka/ingest-storage and Mimir-side
ruler/Alertmanager; it continues to use the module's vmagent, vmalert,
Alertmanager and Grafana. Mimir's ingester, compactor and store-gateway still
use small local PVCs (`mimir_storage_size`, default `10Gi`); metric blocks and
state live in S3-compatible object storage.

The configured buckets must already exist and be writable. Blocks cannot use the
same bucket **and prefix** as ruler and Alertmanager state.

The module sets distinct defaults, so **all three components can share one
bucket**:

- blocks prefix: `blocks` (`mimir_s3_blocks_prefix`)
- ruler prefix: `ruler` (`mimir_s3_ruler_prefix`)
- Alertmanager prefix: `alertmanager` (`mimir_s3_alertmanager_prefix`)

Mimir allows only letters and digits in these prefixes. If you use separate
buckets the prefixes are still harmless; if you share one bucket, keep the
prefixes different (or set `mimir_s3_alertmanager_bucket` to point elsewhere).

### Wasabi

```hcl
module "metrics_hub" {
  source  = "equinilet/metrics-hub/kubernetes"
  version = "0.1.0"

  providers = {
    helm.cluster       = helm
    kubernetes.cluster = kubernetes
  }

  storage_class          = "standard"
  cluster_name           = "my-cluster"
  grafana_admin_password = var.grafana_admin_password

  mimir_enabled = true

  # One Wasabi bucket is enough: the module uses separate object prefixes.
  # Create the bucket before applying.
  mimir_s3_blocks_bucket       = "my-mimir"
  mimir_s3_ruler_bucket        = "my-mimir"
  mimir_s3_alertmanager_bucket = "my-mimir" # optional; defaults to ruler bucket
  mimir_s3_endpoint            = "s3.eu-central-1.wasabisys.com"
  mimir_s3_region              = "eu-central-1"
  mimir_s3_access_key_id       = var.wasabi_access_key_id
  mimir_s3_secret_access_key   = var.wasabi_secret_access_key

  # Wasabi often works with path-style; change if your account requires it.
  # mimir_s3_bucket_lookup_type = "path"
}
```

The endpoint may be written with or without `https://`; the scheme is stripped
and `mimir_s3_insecure` controls HTTP vs HTTPS (leave false for Wasabi). Static
credentials are stored in a Kubernetes Secret and injected into Mimir as
environment variables, never in the Mimir ConfigMap.

### AWS S3

```hcl
module "metrics_hub" {
  source  = "equinilet/metrics-hub/kubernetes"
  version = "0.1.0"

  providers = {
    helm.cluster       = helm
    kubernetes.cluster = kubernetes
  }

  storage_class          = "standard"
  cluster_name           = "my-cluster"
  grafana_admin_password = var.grafana_admin_password

  mimir_enabled = true

  # One S3 bucket is enough: blocks/ruler/Alertmanager use separate prefixes.
  mimir_s3_blocks_bucket = "my-mimir"
  mimir_s3_ruler_bucket  = "my-mimir"
  mimir_s3_region        = "eu-west-2"
  # Leave endpoint null to use the regional AWS S3 endpoint.

  # Either omit access keys and use IAM/IRSA:
  mimir_s3_native_aws_auth_enabled = true

  # ...or provide static keys:
  # mimir_s3_access_key_id         = var.aws_access_key_id
  # mimir_s3_secret_access_key     = var.aws_secret_access_key
}
```

For AWS, `mimir_s3_native_aws_auth_enabled = true` uses the AWS SDK credential
chain (IRSA, instance profile, environment). Leave access keys unset in that
case.

Additional provider parameters can be supplied through
`mimir_s3_storage_class`, `mimir_s3_extra_config` (for example
`send_content_md5`, SSE or provider-specific options) and `mimir_extra_values`
for advanced Helm tuning.

### Mimir outputs and endpoints

With Mimir enabled:

- `tsdb_backend` is `"mimir"`.
- `tsdb_service` is `"mimir"` and `tsdb_port` is `80`.
- `remote_write_url_in_cluster` ends in `/api/v1/push`.
- `remote_write_url_tailnet` uses `https://<namespace>-mimir.<tailnet>/api/v1/push`
  when Tailscale exposure is enabled.
- `tsdb_query_url_in_cluster` points at the Mimir gateway `/prometheus` path.
- The VictoriaMetrics-specific `VictoriaMetricsTooManySeries` alert rule is
  omitted while Mimir is active.

## Optional dashboards and alert rules

- `additional_dashboards` (default `{}`) installs caller-supplied Grafana
  dashboards. Keys are filenames ending in `.json`; values are JSON content,
  usually loaded with `file(...)`. The module ships only the core Kubernetes
  dashboards; integration dashboards such as the cost-exporter one are supplied
  by the caller:

  ```hcl
  additional_dashboards = {
    "costs.json" = file("${path.module}/dashboards/costs.json")
  }
  ```

- `enable_default_rules` (default `true`) installs the generic cluster-health,
  pipeline-health and anomaly-baseline rule groups.
- `enable_application_rules` (default `false`) installs the bundled
  Outlook mailbox-watch rules.
- `enable_cluster_autoscaler_rules` (default `false`) installs rules for
  `cluster_autoscaler_*` metrics.
- `extra_alert_groups` appends your own vmalert groups.

## Placement and namespace

`node_selector` defaults to `{}` and `tolerations` to `[]`, so the module is
portable across clusters. Set them when targeting a dedicated node pool.

`node-exporter` is a DaemonSet that needs host access. When
`node_exporter_enabled = true`, the module adds the privileged Pod Security
Admission label to the namespace it creates; disable it only if node-exporter is
provided separately. Use `namespace_labels` to add or override labels.

`node-exporter` deliberately overrides `nodeSelector` to `{}` so it runs on
every node.

## Gotchas

- **The vmsingle chart's Service is headless by default.** The separate Service
  faces the chart's pod labels; check endpoints if the hostname resolves but
  nothing answers.
- **The charts require Helm >= 3.14.** The Terraform Helm provider v3.2 embeds a
  compatible Helm version; an old local Helm may not render these charts.
- **node-exporter's pod label is `prometheus-node-exporter`.**
- **vmsingle retention and storage:** `retention` and `storage_size` apply to
  the VictoriaMetrics `vmsingle` backend and are ignored while `mimir_enabled =
  true`. `retention` accepts a duration suffix (`30d`, `8w`, `1y`) or a bare
  number meaning months. Growing the PVC also requires growing the filesystem;
  watch your volume-filling alert.

## Provider requirements

```hcl
terraform {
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
```

<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
|------|---------|
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.6 |
| <a name="requirement_helm"></a> [helm](#requirement\_helm) | ~> 3.2 |
| <a name="requirement_kubernetes"></a> [kubernetes](#requirement\_kubernetes) | ~> 3.2 |

## Providers

| Name | Version |
|------|---------|
| <a name="provider_helm.cluster"></a> [helm.cluster](#provider\_helm.cluster) | 3.3.0 |
| <a name="provider_kubernetes.cluster"></a> [kubernetes.cluster](#provider\_kubernetes.cluster) | 3.6.0 |

## Modules

No modules.

## Resources

| Name | Type |
|------|------|
| [helm_release.grafana](https://registry.terraform.io/providers/hashicorp/helm/latest/docs/resources/release) | resource |
| [helm_release.kube_state_metrics](https://registry.terraform.io/providers/hashicorp/helm/latest/docs/resources/release) | resource |
| [helm_release.mimir](https://registry.terraform.io/providers/hashicorp/helm/latest/docs/resources/release) | resource |
| [helm_release.node_exporter](https://registry.terraform.io/providers/hashicorp/helm/latest/docs/resources/release) | resource |
| [helm_release.vmagent](https://registry.terraform.io/providers/hashicorp/helm/latest/docs/resources/release) | resource |
| [helm_release.vmalert](https://registry.terraform.io/providers/hashicorp/helm/latest/docs/resources/release) | resource |
| [helm_release.vmsingle](https://registry.terraform.io/providers/hashicorp/helm/latest/docs/resources/release) | resource |
| [kubernetes_config_map_v1.dashboards](https://registry.terraform.io/providers/hashicorp/kubernetes/latest/docs/resources/config_map_v1) | resource |
| [kubernetes_ingress_v1.grafana](https://registry.terraform.io/providers/hashicorp/kubernetes/latest/docs/resources/ingress_v1) | resource |
| [kubernetes_ingress_v1.tsdb](https://registry.terraform.io/providers/hashicorp/kubernetes/latest/docs/resources/ingress_v1) | resource |
| [kubernetes_namespace_v1.observability](https://registry.terraform.io/providers/hashicorp/kubernetes/latest/docs/resources/namespace_v1) | resource |
| [kubernetes_network_policy_v1.allow](https://registry.terraform.io/providers/hashicorp/kubernetes/latest/docs/resources/network_policy_v1) | resource |
| [kubernetes_network_policy_v1.default_deny](https://registry.terraform.io/providers/hashicorp/kubernetes/latest/docs/resources/network_policy_v1) | resource |
| [kubernetes_network_policy_v1.vmagent_egress](https://registry.terraform.io/providers/hashicorp/kubernetes/latest/docs/resources/network_policy_v1) | resource |
| [kubernetes_persistent_volume_claim_v1.vmsingle](https://registry.terraform.io/providers/hashicorp/kubernetes/latest/docs/resources/persistent_volume_claim_v1) | resource |
| [kubernetes_secret_v1.alertmanager_slack](https://registry.terraform.io/providers/hashicorp/kubernetes/latest/docs/resources/secret_v1) | resource |
| [kubernetes_secret_v1.grafana_admin](https://registry.terraform.io/providers/hashicorp/kubernetes/latest/docs/resources/secret_v1) | resource |
| [kubernetes_secret_v1.mimir_s3](https://registry.terraform.io/providers/hashicorp/kubernetes/latest/docs/resources/secret_v1) | resource |
| [kubernetes_service_v1.mimir](https://registry.terraform.io/providers/hashicorp/kubernetes/latest/docs/resources/service_v1) | resource |
| [kubernetes_service_v1.vmsingle](https://registry.terraform.io/providers/hashicorp/kubernetes/latest/docs/resources/service_v1) | resource |

## Inputs

| Name | Description | Type | Default | Required |
|------|-------------|------|---------|:--------:|
| <a name="input_additional_dashboards"></a> [additional\_dashboards](#input\_additional\_dashboards) | Additional Grafana dashboards to provision. The map key is the filename<br/>(must end in `.json`) and the value is the dashboard JSON content, usually<br/>loaded by the caller with `file(...)`. Each value becomes a ConfigMap; the<br/>ConfigMap name is the filename with `.json` removed. A caller-supplied key<br/>overrides a built-in dashboard with the same filename. | `map(string)` | `{}` | no |
| <a name="input_alertmanager_resources"></a> [alertmanager\_resources](#input\_alertmanager\_resources) | Resources for Alertmanager. | <pre>object({<br/>    requests = optional(map(string), {})<br/>    limits   = optional(map(string), {})<br/>  })</pre> | <pre>{<br/>  "limits": {<br/>    "cpu": "250m",<br/>    "memory": "256Mi"<br/>  },<br/>  "requests": {<br/>    "cpu": "50m",<br/>    "memory": "128Mi"<br/>  }<br/>}</pre> | no |
| <a name="input_alertmanager_storage_size"></a> [alertmanager\_storage\_size](#input\_alertmanager\_storage\_size) | Size of the Alertmanager volume, which holds the notification log and<br/>silences so they survive a restart.<br/><br/>Do not shrink this to match Alertmanager's actual (tiny) data footprint:<br/>the chart defaults to 50Mi and many block storage providers enforce larger<br/>minimum volume sizes, which would leave the PVC Pending forever. | `string` | `"10Gi"` | no |
| <a name="input_cluster_name"></a> [cluster\_name](#input\_cluster\_name) | Value of the `cluster` label attached to every metric this cluster ships.<br/><br/>Required, with no default, because the standard Kubernetes dashboards<br/>template on a `cluster` variable and filter every query by it. Without this<br/>the variable resolves to nothing and every panel renders blank.<br/><br/>Other clusters shipping into the same TSDB should set the same label so the<br/>series remain distinguishable. | `string` | n/a | yes |
| <a name="input_create_namespace"></a> [create\_namespace](#input\_create\_namespace) | Create the namespace as part of this module. Set to false when the caller<br/>owns the namespace, for example to share it with other workloads or to<br/>manage Pod Security Admission labels externally. | `bool` | `true` | no |
| <a name="input_enable_application_rules"></a> [enable\_application\_rules](#input\_enable\_application\_rules) | Install application-specific alert rules bundled with the module (currently<br/>the Outlook mailbox-watch rules). Leave false for generic deployments and<br/>supply your own rules through `extra_alert_groups`. | `bool` | `false` | no |
| <a name="input_enable_cluster_autoscaler_rules"></a> [enable\_cluster\_autoscaler\_rules](#input\_enable\_cluster\_autoscaler\_rules) | Install alert rules for `cluster_autoscaler_*` metrics. Enable only when<br/>the cluster autoscaler is deployed and scraped in this cluster. | `bool` | `false` | no |
| <a name="input_enable_default_rules"></a> [enable\_default\_rules](#input\_enable\_default\_rules) | Install the built-in cluster-health, pipeline-health and anomaly-baseline alert rule groups. | `bool` | `true` | no |
| <a name="input_expected_alerts_slack_channel"></a> [expected\_alerts\_slack\_channel](#input\_expected\_alerts\_slack\_channel) | Slack channel for known/expected conditions rather than action items (e.g. NamespaceCPUStepChange). Defaults to the main Slack channel. | `string` | `null` | no |
| <a name="input_extra_alert_groups"></a> [extra\_alert\_groups](#input\_extra\_alert\_groups) | Additional vmalert alert groups appended to the built-in rule groups. | `list(any)` | `[]` | no |
| <a name="input_extra_scrape_configs"></a> [extra\_scrape\_configs](#input\_extra\_scrape\_configs) | Additional Prometheus-format scrape\_configs merged into the in-cluster vmagent. | `list(any)` | `[]` | no |
| <a name="input_grafana_admin_password"></a> [grafana\_admin\_password](#input\_grafana\_admin\_password) | Grafana admin password. Stored in a Kubernetes Secret and referenced by the<br/>chart via `admin.existingSecret`, so it never lands in Helm release<br/>metadata. Note it will still be in Terraform state. | `string` | n/a | yes |
| <a name="input_grafana_admin_user"></a> [grafana\_admin\_user](#input\_grafana\_admin\_user) | Grafana admin username. | `string` | `"admin"` | no |
| <a name="input_grafana_external_url"></a> [grafana\_external\_url](#input\_grafana\_external\_url) | URL included in alert notification text. Defaults to the derived Tailscale<br/>Grafana URL when `tailscale_expose` is true, and is omitted from messages<br/>when no external URL is known. Set this when Grafana is reached through a<br/>non-Tailscale ingress, VPN or load balancer. | `string` | `null` | no |
| <a name="input_grafana_resources"></a> [grafana\_resources](#input\_grafana\_resources) | Resources for Grafana. | <pre>object({<br/>    requests = optional(map(string), {})<br/>    limits   = optional(map(string), {})<br/>  })</pre> | <pre>{<br/>  "limits": {<br/>    "cpu": "1",<br/>    "memory": "1Gi"<br/>  },<br/>  "requests": {<br/>    "cpu": "100m",<br/>    "memory": "256Mi"<br/>  }<br/>}</pre> | no |
| <a name="input_grafana_storage_size"></a> [grafana\_storage\_size](#input\_grafana\_storage\_size) | Size of the Grafana volume, which holds the SQLite DB and any uploaded dashboards. | `string` | `"10Gi"` | no |
| <a name="input_helm_timeout"></a> [helm\_timeout](#input\_helm\_timeout) | Seconds to wait for each Helm release to become ready. | `number` | `600` | no |
| <a name="input_metric_drop_labels"></a> [metric\_drop\_labels](#input\_metric\_drop\_labels) | Label names to drop as cardinality governance. With Mimir enabled they are<br/>configured as Mimir `limits.drop_labels`; with vmsingle they are applied as<br/>a `labeldrop` relabel rule on every built-in vmagent scrape job. Choose<br/>only labels that dashboards and alert rules do not rely on. | `list(string)` | `[]` | no |
| <a name="input_mimir_enabled"></a> [mimir\_enabled](#input\_mimir\_enabled) | Deploy Grafana Mimir as the metrics TSDB instead of VictoriaMetrics<br/>vmsingle. Mimir stores metric blocks, ruler state and Alertmanager state in<br/>S3-compatible object storage.<br/><br/>Requires Kubernetes >= 1.32 for the pinned mimir-distributed chart and an<br/>object storage bucket created outside this module. When false, vmsingle is<br/>deployed and the Mimir resources are omitted.<br/><br/>The vmsingle data PVC is managed by Terraform. Enabling Mimir destroys that<br/>PVC if vmsingle was previously active; disabling Mimir creates a fresh PVC<br/>when returning to VictoriaMetrics. | `bool` | `false` | no |
| <a name="input_mimir_extra_values"></a> [mimir\_extra\_values](#input\_mimir\_extra\_values) | Additional top-level Helm values for the `mimir-distributed` chart. These<br/>are merged after the module defaults and can override component placement,<br/>replicas, resources or advanced Mimir settings. Merge is top-level: a key<br/>such as `ingester` replaces the module-provided block for that component, so<br/>include its required fields (placement, persistentVolume) if you override<br/>it. Prefer the dedicated S3 variables for storage configuration. | `map(any)` | `{}` | no |
| <a name="input_mimir_ingestion_burst_size"></a> [mimir\_ingestion\_burst\_size](#input\_mimir\_ingestion\_burst\_size) | Per-tenant Mimir ingestion burst size in samples. | `number` | `2000000` | no |
| <a name="input_mimir_ingestion_rate"></a> [mimir\_ingestion\_rate](#input\_mimir\_ingestion\_rate) | Per-tenant Mimir ingestion rate limit in samples per second. | `number` | `200000` | no |
| <a name="input_mimir_max_global_series_per_metric"></a> [mimir\_max\_global\_series\_per\_metric](#input\_mimir\_max\_global\_series\_per\_metric) | Maximum in-memory series per metric name across the Mimir cluster for the<br/>shared tenant. 0 disables the limit. This is the main cardinality guard:<br/>one runaway label pair cannot consume the whole per-user series budget. | `number` | `0` | no |
| <a name="input_mimir_max_global_series_per_user"></a> [mimir\_max\_global\_series\_per\_user](#input\_mimir\_max\_global\_series\_per\_user) | Maximum in-memory series per tenant across the Mimir cluster. The<br/>single-tenant default in Mimir is 150000, which is too low for a cluster<br/>scraping Kubernetes and application metrics into the shared tenant. Set 0<br/>to disable the limit. | `number` | `1000000` | no |
| <a name="input_mimir_max_label_name_length"></a> [mimir\_max\_label\_name\_length](#input\_mimir\_max\_label\_name\_length) | Maximum accepted label name length in Mimir. | `number` | `1024` | no |
| <a name="input_mimir_max_label_names_per_series"></a> [mimir\_max\_label\_names\_per\_series](#input\_mimir\_max\_label\_names\_per\_series) | Maximum number of label names accepted on a Mimir series. | `number` | `30` | no |
| <a name="input_mimir_max_label_value_length"></a> [mimir\_max\_label\_value\_length](#input\_mimir\_max\_label\_value\_length) | Maximum accepted label value length in Mimir. Also applies to metric names. | `number` | `2048` | no |
| <a name="input_mimir_s3_access_key_id"></a> [mimir\_s3\_access\_key\_id](#input\_mimir\_s3\_access\_key\_id) | S3 access key ID. Set together with `mimir_s3_secret_access_key`. Leave both<br/>null when using IAM roles / instance credentials (`native_aws_auth_enabled`<br/>or the AWS SDK default chain) instead of static keys. Stored in a Kubernetes<br/>Secret and injected as an environment variable, not written into the Mimir<br/>ConfigMap. | `string` | `null` | no |
| <a name="input_mimir_s3_alertmanager_bucket"></a> [mimir\_s3\_alertmanager\_bucket](#input\_mimir\_s3\_alertmanager\_bucket) | Optional separate bucket for Alertmanager state. Defaults to<br/>`mimir_s3_ruler_bucket`, matching the Mimir Helm chart's default behavior. | `string` | `null` | no |
| <a name="input_mimir_s3_alertmanager_prefix"></a> [mimir\_s3\_alertmanager\_prefix](#input\_mimir\_s3\_alertmanager\_prefix) | Object storage prefix for Mimir Alertmanager state. Must differ from the<br/>blocks prefix when they share a bucket. Only letters and digits are allowed<br/>by Mimir; empty string means the bucket root. | `string` | `"alertmanager"` | no |
| <a name="input_mimir_s3_blocks_bucket"></a> [mimir\_s3\_blocks\_bucket](#input\_mimir\_s3\_blocks\_bucket) | S3-compatible bucket for Mimir blocks storage. Required when<br/>`mimir_enabled` is true. It may be the same bucket as ruler/Alertmanager as<br/>long as the configured storage prefixes differ; the module defaults those<br/>prefixes to `blocks`, `ruler` and `alertmanager`. | `string` | `null` | no |
| <a name="input_mimir_s3_blocks_prefix"></a> [mimir\_s3\_blocks\_prefix](#input\_mimir\_s3\_blocks\_prefix) | Object storage prefix for Mimir blocks. Mimir requires this to differ from<br/>the ruler and Alertmanager prefixes when they share a bucket. Only letters<br/>and digits are allowed by Mimir; empty string means the bucket root. | `string` | `"blocks"` | no |
| <a name="input_mimir_s3_bucket_lookup_type"></a> [mimir\_s3\_bucket\_lookup\_type](#input\_mimir\_s3\_bucket\_lookup\_type) | S3 bucket lookup style. Supported values are `auto`, `path` and<br/>`virtual-hosted`. Some S3-compatible providers require `path`. | `string` | `"auto"` | no |
| <a name="input_mimir_s3_endpoint"></a> [mimir\_s3\_endpoint](#input\_mimir\_s3\_endpoint) | S3-compatible endpoint in hostname[:port] form. For example Wasabi:<br/>  s3.eu-central-1.wasabisys.com<br/>For AWS S3 the endpoint can be omitted to use the regional AWS endpoint.<br/>A leading http:// or https:// and trailing slash are stripped; control HTTP<br/>vs HTTPS with `mimir_s3_insecure`. | `string` | `null` | no |
| <a name="input_mimir_s3_extra_config"></a> [mimir\_s3\_extra\_config](#input\_mimir\_s3\_extra\_config) | Additional flat keys merged into every Mimir S3 storage configuration<br/>(blocks, ruler and Alertmanager). Useful for provider-specific options such<br/>as `send_content_md5`, `sse` or timeouts. Values are rendered into the<br/>Mimir ConfigMap, so do not put credentials here; use the dedicated<br/>`mimir_s3_access_key_id` and `mimir_s3_secret_access_key` variables. | `map(any)` | `{}` | no |
| <a name="input_mimir_s3_insecure"></a> [mimir\_s3\_insecure](#input\_mimir\_s3\_insecure) | Use http:// instead of https:// for the S3 endpoint. Normally false for Wasabi and AWS S3. | `bool` | `false` | no |
| <a name="input_mimir_s3_native_aws_auth_enabled"></a> [mimir\_s3\_native\_aws\_auth\_enabled](#input\_mimir\_s3\_native\_aws\_auth\_enabled) | Use the AWS SDK default credential chain (including IRSA, EC2 instance<br/>profiles and environment variables) instead of static access keys. Leave<br/>false when supplying `mimir_s3_access_key_id` and<br/>`mimir_s3_secret_access_key` for Wasabi or another S3-compatible provider. | `bool` | `false` | no |
| <a name="input_mimir_s3_region"></a> [mimir\_s3\_region](#input\_mimir\_s3\_region) | S3 region used for request signing, for example eu-central-1 for Wasabi or<br/>us-east-1 for AWS S3. Required when `mimir_enabled` is true. | `string` | `null` | no |
| <a name="input_mimir_s3_ruler_bucket"></a> [mimir\_s3\_ruler\_bucket](#input\_mimir\_s3\_ruler\_bucket) | S3-compatible bucket for Mimir ruler and Alertmanager state. Required when<br/>`mimir_enabled` is true. It may be the same bucket as blocks if the<br/>storage prefixes differ. | `string` | `null` | no |
| <a name="input_mimir_s3_ruler_prefix"></a> [mimir\_s3\_ruler\_prefix](#input\_mimir\_s3\_ruler\_prefix) | Object storage prefix for Mimir ruler state. Must differ from the blocks<br/>prefix when they share a bucket. Only letters and digits are allowed by<br/>Mimir; empty string means the bucket root. | `string` | `"ruler"` | no |
| <a name="input_mimir_s3_secret_access_key"></a> [mimir\_s3\_secret\_access\_key](#input\_mimir\_s3\_secret\_access\_key) | S3 secret access key. Set together with `mimir_s3_access_key_id`. | `string` | `null` | no |
| <a name="input_mimir_s3_storage_class"></a> [mimir\_s3\_storage\_class](#input\_mimir\_s3\_storage\_class) | Optional S3 storage class for uploaded blocks, for example STANDARD\_IA on AWS. Leave null for the provider default. | `string` | `null` | no |
| <a name="input_mimir_s3_tls_insecure_skip_verify"></a> [mimir\_s3\_tls\_insecure\_skip\_verify](#input\_mimir\_s3\_tls\_insecure\_skip\_verify) | Skip TLS certificate verification when connecting to the S3 endpoint. Do not enable this for Wasabi or AWS S3. | `bool` | `false` | no |
| <a name="input_mimir_storage_size"></a> [mimir\_storage\_size](#input\_mimir\_storage\_size) | Size of each local PVC used by Mimir components (ingester, compactor and store-gateway). Must satisfy the storage class minimum. | `string` | `"10Gi"` | no |
| <a name="input_namespace"></a> [namespace](#input\_namespace) | Namespace for the observability stack. When Tailscale exposure is enabled,<br/>the hostname of an exposed Service is derived from `<namespace>-<service>`,<br/>so renaming this changes the MagicDNS names your remote\_write endpoint uses. | `string` | `"observability"` | no |
| <a name="input_namespace_labels"></a> [namespace\_labels](#input\_namespace\_labels) | Additional labels applied to the namespace when `create_namespace` is true.<br/>Labels managed by the module (such as the privileged Pod Security label<br/>required by node-exporter) are merged with these values. | `map(string)` | `{}` | no |
| <a name="input_network_policies_enabled"></a> [network\_policies\_enabled](#input\_network\_policies\_enabled) | Create default-deny ingress/egress NetworkPolicies for the observability<br/>namespace with explicit allowances for in-namespace traffic, the Tailscale<br/>operator namespace, DNS, public HTTPS, the Kubernetes API server port 6443<br/>and vmagent scraping. Requires a CNI that enforces NetworkPolicy (for example<br/>Calico or Cilium); on other CNIs the objects are accepted but not enforced. | `bool` | `false` | no |
| <a name="input_network_policy_internal_cidrs"></a> [network\_policy\_internal\_cidrs](#input\_network\_policy\_internal\_cidrs) | Internal CIDRs vmagent may egress to for node/kubelet and cluster target<br/>scraping. The defaults cover RFC1918 and Tailscale CGNAT ranges; replace<br/>them with narrower node/pod CIDRs when the provider network is known. | `list(string)` | <pre>[<br/>  "10.0.0.0/8",<br/>  "172.16.0.0/12",<br/>  "192.168.0.0/16",<br/>  "100.64.0.0/10"<br/>]</pre> | no |
| <a name="input_network_policy_tailscale_namespace"></a> [network\_policy\_tailscale\_namespace](#input\_network\_policy\_tailscale\_namespace) | Namespace containing the Tailscale operator and its proxy pods allowed to reach Grafana/TSDB. | `string` | `"tailscale"` | no |
| <a name="input_node_exporter_enabled"></a> [node\_exporter\_enabled](#input\_node\_exporter\_enabled) | Deploy node-exporter and scrape it for node CPU, memory, disk and network<br/>metrics. Disable only when node-exporter is provided by another component;<br/>both the DaemonSet and its scrape job are then omitted. | `bool` | `true` | no |
| <a name="input_node_selector"></a> [node\_selector](#input\_node\_selector) | nodeSelector for the observability pods. Empty by default so the module is<br/>portable across clusters; set this to target a dedicated node pool when one<br/>exists. | `map(string)` | `{}` | no |
| <a name="input_retention"></a> [retention](#input\_retention) | VictoriaMetrics `vmsingle` metrics retention. Accepts a duration with a unit<br/>suffix (`30d`, `8w`, `1y`) or a bare number meaning months. Ignored when<br/>`mimir_enabled` is true. | `string` | `"30d"` | no |
| <a name="input_scrape_interval"></a> [scrape\_interval](#input\_scrape\_interval) | Default scrape interval for the in-cluster vmagent. | `string` | `"30s"` | no |
| <a name="input_self_healing_slack_channel"></a> [self\_healing\_slack\_channel](#input\_self\_healing\_slack\_channel) | Slack channel for alerts the cluster is expected to resolve itself (e.g. NodeCPUOutlier). Defaults to the main Slack channel. | `string` | `null` | no |
| <a name="input_slack_channel"></a> [slack\_channel](#input\_slack\_channel) | Slack channel to post to, e.g. "#alerts". Defaults to #alerts when a webhook is set. | `string` | `null` | no |
| <a name="input_slack_webhook_url"></a> [slack\_webhook\_url](#input\_slack\_webhook\_url) | Slack incoming webhook URL. When set, Alertmanager is configured with a<br/>Slack receiver and this value is mounted from a Kubernetes Secret and read<br/>via `api_url_file`, so it never lands in the Alertmanager config ConfigMap.<br/><br/>When null, Alertmanager still runs but uses a `devnull` receiver: rules are<br/>evaluated and alerts reach Alertmanager, they are simply not delivered. | `string` | `null` | no |
| <a name="input_storage_class"></a> [storage\_class](#input\_storage\_class) | StorageClass for the TSDB, Grafana and Alertmanager volumes.<br/><br/>Required, with no default, because the classes available depend on the<br/>cluster and provider and the failure is silent - the PVC simply never<br/>binds. The class must support ReadWriteOnce block storage and the minimum<br/>volume size it imposes; some providers reject volumes below 10Gi or 40Gi. | `string` | n/a | yes |
| <a name="input_storage_size"></a> [storage\_size](#input\_storage\_size) | Size of the VictoriaMetrics TSDB volume. | `string` | `"100Gi"` | no |
| <a name="input_tailnet_domain"></a> [tailnet\_domain](#input\_tailnet\_domain) | Tailnet MagicDNS domain, for example `<your-tailnet>.ts.net`. Required when<br/>`tailscale_expose` is true; leave null when Tailscale is not used. | `string` | `null` | no |
| <a name="input_tailscale_expose"></a> [tailscale\_expose](#input\_tailscale\_expose) | Expose the TSDB and Grafana through Tailscale Ingress resources (HTTPS).<br/><br/>Requires the Tailscale Kubernetes operator, its `tailscale.com` resources<br/>and the `tailscale` ingress class to already exist in the cluster. When<br/>false, both Services remain ClusterIP and no Tailscale resources or<br/>annotations are created. Enable this only when Tailscale is installed; use<br/>`grafana_external_url` and your own ingress/load balancer for other network<br/>paths. | `bool` | `false` | no |
| <a name="input_tolerations"></a> [tolerations](#input\_tolerations) | Tolerations for every observability pod, matching any taints on the target node pool. | <pre>list(object({<br/>    key      = string<br/>    operator = optional(string, "Equal")<br/>    value    = optional(string)<br/>    effect   = optional(string)<br/>  }))</pre> | `[]` | no |
| <a name="input_vmagent_resources"></a> [vmagent\_resources](#input\_vmagent\_resources) | Resources for the in-cluster scraper. | <pre>object({<br/>    requests = optional(map(string), {})<br/>    limits   = optional(map(string), {})<br/>  })</pre> | <pre>{<br/>  "limits": {<br/>    "cpu": "500m",<br/>    "memory": "1Gi"<br/>  },<br/>  "requests": {<br/>    "cpu": "100m",<br/>    "memory": "256Mi"<br/>  }<br/>}</pre> | no |
| <a name="input_vmalert_resources"></a> [vmalert\_resources](#input\_vmalert\_resources) | Resources for the alert rule evaluator. | <pre>object({<br/>    requests = optional(map(string), {})<br/>    limits   = optional(map(string), {})<br/>  })</pre> | <pre>{<br/>  "limits": {<br/>    "cpu": "500m",<br/>    "memory": "512Mi"<br/>  },<br/>  "requests": {<br/>    "cpu": "50m",<br/>    "memory": "128Mi"<br/>  }<br/>}</pre> | no |
| <a name="input_vmsingle_max_daily_series"></a> [vmsingle\_max\_daily\_series](#input\_vmsingle\_max\_daily\_series) | VictoriaMetrics `storage.maxDailySeries` daily cardinality limiter. 0 disables it. | `number` | `0` | no |
| <a name="input_vmsingle_max_hourly_series"></a> [vmsingle\_max\_hourly\_series](#input\_vmsingle\_max\_hourly\_series) | VictoriaMetrics `storage.maxHourlySeries` cardinality limiter for the<br/>vmsingle backend. 0 disables the hourly limit. Counts unique new series per<br/>hour; existing series continue. | `number` | `0` | no |
| <a name="input_vmsingle_max_labels_per_timeseries"></a> [vmsingle\_max\_labels\_per\_timeseries](#input\_vmsingle\_max\_labels\_per\_timeseries) | VictoriaMetrics `maxLabelsPerTimeseries` limit for vmsingle. | `number` | `30` | no |
| <a name="input_vmsingle_resources"></a> [vmsingle\_resources](#input\_vmsingle\_resources) | Resources for the TSDB. Memory matters more than CPU here: VictoriaMetrics<br/>caches index and metadata in RAM, and roughly 1-2 GB is sensible per few<br/>million active series. Size the node accordingly. | <pre>object({<br/>    requests = optional(map(string), {})<br/>    limits   = optional(map(string), {})<br/>  })</pre> | <pre>{<br/>  "limits": {<br/>    "cpu": "2",<br/>    "memory": "6Gi"<br/>  },<br/>  "requests": {<br/>    "cpu": "500m",<br/>    "memory": "2Gi"<br/>  }<br/>}</pre> | no |

## Outputs

| Name | Description |
|------|-------------|
| <a name="output_grafana_datasource_name"></a> [grafana\_datasource\_name](#output\_grafana\_datasource\_name) | Name of the provisioned Grafana Prometheus-compatible datasource. |
| <a name="output_grafana_tailnet_hostname"></a> [grafana\_tailnet\_hostname](#output\_grafana\_tailnet\_hostname) | MagicDNS name where Grafana is reachable when Tailscale exposure is enabled. |
| <a name="output_namespace"></a> [namespace](#output\_namespace) | Namespace the observability stack runs in. |
| <a name="output_remote_write_url_in_cluster"></a> [remote\_write\_url\_in\_cluster](#output\_remote\_write\_url\_in\_cluster) | Namespace-qualified remote-write endpoint for workloads inside this cluster. |
| <a name="output_remote_write_url_tailnet"></a> [remote\_write\_url\_tailnet](#output\_remote\_write\_url\_tailnet) | HTTPS remote-write endpoint reachable from other clusters over the tailnet<br/>when `tailscale_expose` is true and `tailnet_domain` is set; null otherwise.<br/>The Tailscale Ingress terminates HTTPS with a certificate for this hostname. |
| <a name="output_tailscale_expose"></a> [tailscale\_expose](#output\_tailscale\_expose) | Whether the services are exposed on the tailnet. |
| <a name="output_tsdb_backend"></a> [tsdb\_backend](#output\_tsdb\_backend) | Active metrics TSDB backend. |
| <a name="output_tsdb_port"></a> [tsdb\_port](#output\_tsdb\_port) | Port of the active TSDB Service. |
| <a name="output_tsdb_query_url_in_cluster"></a> [tsdb\_query\_url\_in\_cluster](#output\_tsdb\_query\_url\_in\_cluster) | Namespace-qualified Prometheus-compatible query URL for the active TSDB. |
| <a name="output_tsdb_service"></a> [tsdb\_service](#output\_tsdb\_service) | In-cluster Service name of the active TSDB. |
| <a name="output_vmsingle_port"></a> [vmsingle\_port](#output\_vmsingle\_port) | VictoriaMetrics port when vmsingle is the active TSDB; null when Mimir is used. |
| <a name="output_vmsingle_service"></a> [vmsingle\_service](#output\_vmsingle\_service) | VictoriaMetrics Service name when vmsingle is the active TSDB; null when Mimir is used. |
<!-- END_TF_DOCS -->

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for the development loop, commit hooks,
validation pipeline and release process. Coding agents should follow
[AGENTS.md](AGENTS.md).

Security reports: see [SECURITY.md](SECURITY.md). Community expectations are in
[CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md).

## License

The module code is MIT — see [LICENSE](LICENSE). The bundled Kubernetes
dashboards are derived from the Apache-2.0-licensed
`dotdc/grafana-dashboards-kubernetes` project; see
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) and
[LICENSES/Apache-2.0.txt](LICENSES/Apache-2.0.txt).
