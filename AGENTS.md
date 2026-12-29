# Agent instructions — terraform-kubernetes-metrics-hub

This file is for any coding agent working in this repository. It is
intentionally tool-agnostic: do not replace it with assistant-specific
instructions. Humans can use [CONTRIBUTING.md](CONTRIBUTING.md) and this file as
the implementation checklist.

## What this repo is

A standalone Terraform module that deploys a central Kubernetes metrics hub:
a TSDB (VictoriaMetrics `vmsingle` or Grafana Mimir), vmagent, Grafana,
Alertmanager/vmalert, kube-state-metrics and node-exporter.

It is a **library, not a root configuration**. Do not run `terraform apply`,
`kubectl` or `helm` to make changes here. Consumers apply this module through
their own root stack.

## One rule

Before finishing any change, run:

```sh
./scripts/check.sh
```

This is the source of truth for the commit hook and the PR pipeline. It runs:

- `terraform fmt -check -recursive`
- `terraform test` against `tests/`
- `terraform init -backend=false` / `terraform validate` for every example root
- dashboard JSON syntax checks

Do not run `terraform validate` on the repository root: the module declares
provider `configuration_aliases` and is only valid in the context of a caller.
The `tests/*.tftest.hcl` files mock those aliased providers, and the examples
under `examples/` are the validation roots.

Do not git commit, tag, or push unless the user explicitly asks.

## Before changing code

1. Read [README.md](README.md), [CONTRIBUTING.md](CONTRIBUTING.md), and the
   relevant `.tf` file(s) and comments.
2. Keep changes backward compatible unless the user explicitly asks for a
   breaking interface change. Variable/output/default changes are consumer
   breaking changes and need a semver release.
3. Update `variables.tf` descriptions and validations, `README.md`, and any
   relevant `profiles/*.tfvars` together with the implementation.
4. Never commit secrets, credentials, Terraform state, local plan files, or
   local `.tfvars` files. Only the non-secret `profiles/*.tfvars` are tracked.

## File map

| File | Responsibility |
|---|---|
| `main.tf` | Terraform/provider requirements, provider aliases, shared locals |
| `variables.tf` / `outputs.tf` | Public module interface |
| `mimir.tf` | Optional Mimir backend, object-storage config, gateway |
| `victoria_metrics.tf` | vmsingle, vmagent, scrape jobs, vmsingle PVC |
| `grafana.tf` | Grafana release, datasource, sidecar, dashboard provisioning |
| `dashboards.tf` / `dashboards/*.json` | Built-in dashboard ConfigMaps and core dashboards |
| `ingress.tf` | Tailscale Ingress resources for Grafana and the TSDB |
| `network_policies.tf` | Optional namespace NetworkPolicies |
| `alerting.tf` / `rules.tf` | vmalert/Alertmanager wiring and alert rule groups |
| `kube_state_metrics.tf` / `node_exporter.tf` | Supporting exporters |
| `profiles/*.tfvars` | Intentionally committed, non-secret environment profiles |
| `tests/*.tftest.hcl` | Mocked-provider Terraform tests (no cluster required) |
| `examples/*` | Consumer roots used as validation fixtures |
| `scripts/check.sh` | Shared local hook and CI validation entrypoint |
| `.github/workflows/ci.yml` | PR/push pipeline |

## Non-obvious constraints — do not "fix" without understanding

- **Provider aliases are part of the interface.** `helm` and `kubernetes`
  providers are supplied by the caller as `helm.cluster` and
  `kubernetes.cluster`. Do not add provider blocks to the module and do not
  remove the aliases.
- **`vmsingle`'s PVC is Terraform-managed.** The chart mounts
  `kubernetes_persistent_volume_claim_v1.vmsingle` through `existingClaim`; the
  PVC is `count = var.mimir_enabled ? 0 : 1`. Enabling Mimir destroys that PVC;
  disabling Mimir creates a fresh one. Preserve this lifecycle unless the user
  explicitly asks to change the storage migration.
- **Tailscale exposure is HTTPS Ingress, not raw Service exposure.** Grafana and
  the TSDB are exposed through Tailscale Ingress resources; their Services stay
  `ClusterIP`. `remote_write_url_tailnet` is an HTTPS URL. Do not reintroduce the
  `tailscale.com/expose` Service annotation or a LoadBalancer class.
- **Mimir gateway compatibility route is load-bearing.** vmalert must use the
  gateway path `/api/v1/write`, which the gateway rewrites to `/api/v1/push`.
  Mimir also disables vmalert's remote-read state restore because its restore
  query uses MetricsQL-only `default_rollup`. Keep the gateway route in
  `mimir.tf` and the vmalert `remoteRead` condition in `grafana.tf` consistent
  with `var.mimir_enabled`.
- **Mimir single-bucket support depends on distinct prefixes.** Blocks, ruler
  and Alertmanager may share one bucket only because their prefixes differ and
  Mimir prefixes allow letters/digits only. Do not collapse the prefixes. The
  buckets themselves are created outside this module; S3 credentials are read
  from a Kubernetes Secret and injected as environment variables, never written
  into the Mimir ConfigMap. Keep S3 TLS verification enabled by default.
- **Grafana dashboard sidecar has a deliberate VKE CA workaround.** The sidecar
  uses `resource = "configmap"` (the chart default `both` can hang on Secret
  listing) and `DISABLE_X509_STRICT_VERIFICATION=true` for the Python client's
  strict X.509 validation against VKE's CA. Do not replace this with
  `SKIP_TLS_VERIFY=true`; keep normal certificate verification enabled.
- **Dashboards are ConfigMaps, not chart values.** Built-in dashboards live in
  `dashboards/`. The module only ships core Kubernetes dashboards; optional
  integration dashboards are supplied by the caller through
  `additional_dashboards`. Do not reintroduce the cost dashboard or an
  `enable_cost_dashboard` flag into this repository.
- **`additional_dashboards` is a map of filename to JSON content.** Keys must end
  in `.json`; the ConfigMap name drops that suffix. Caller-supplied keys merge
  with built-in dashboards and can override a built-in filename. Keep the
  validation and the map merge behavior in `dashboards.tf`.
- **NetworkPolicies are optional and profile-enabled.** Defaults are false in
  the module but the profiles enable them. The allow rules cover in-namespace
  traffic, the Tailscale namespace, DNS, public HTTPS, Kubernetes API port 6443
  and vmagent's internal scrape CIDRs. Changing these can break the Grafana
  sidecar, kube-state-metrics, Mimir object-storage access or remote ingestion;
  run the checks and verify all components when touching them.
- **Cardinality governance is deliberate.** `metric_drop_labels` is applied via
  Mimir `limits.drop_labels` or vmagent `labeldrop` for vmsingle; Mimir and
  vmsingle also have series/label limits. Changing label drops changes series
  identity; historical series with the old labels remain in storage until they
  age out or are compacted. Check the bundled dashboards/rules before changing
  the drop list.
- **Alert rules must be valid for both backends.** Mimir is PromQL-based:
  vmalert omits the VictoriaMetrics-only series-limit rule, and
  `ScrapeJobVanished` is gated to use `label_set` for vmsingle and
  `label_replace` for Mimir. Do not add MetricsQL-only functions to rules that
  Mimir evaluates. Keep Grafana URLs and alert text consistent with the
  tailnet/external URL inputs.
- **Chart pins are intentional.** `grafana-community/grafana` is used instead of
  the deprecated `grafana/grafana`; chart versions are pinned in `.tf` and
  documented in the README. Bump them only with example validation and a
  README update if behaviour or versions change.
- **Profiles are committed but `.tfvars` generally is not.** The module
  `.gitignore` has `!profiles/*.tfvars`; keep that exception and keep profiles
  secret-free.
- **Terraform version status lives in the README matrix.** Update
  `## Terraform version matrix` after validating a new Terraform release; do
  not claim a version is tested unless it was actually run.

## Releasing

A release is a semver git tag (`vX.Y.Z`). Update the README, examples and
profile values as needed, run `./scripts/check.sh`, then tag and push when the
user asks. The Terraform Registry publishes tagged module versions.
