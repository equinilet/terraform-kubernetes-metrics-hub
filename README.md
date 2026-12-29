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

The usage snippets use a local sibling checkout for `source`. When consuming the
module from another repository, replace it with the published module source or a
tagged `git::` URL for this repository.

```hcl
module "metrics_hub" {
  source = "../terraform-kubernetes-metrics-hub"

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
  source = "../terraform-kubernetes-metrics-hub"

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
  source = "../terraform-kubernetes-metrics-hub"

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
  source = "../terraform-kubernetes-metrics-hub"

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

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for the development loop, commit hooks,
validation pipeline and release process. Coding agents should follow
[AGENTS.md](AGENTS.md).

## License

MIT — see [LICENSE](LICENSE).
