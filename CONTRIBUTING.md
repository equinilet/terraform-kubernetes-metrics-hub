# Contributing to terraform-kubernetes-metrics-hub

Thanks for your interest. This repository is a standalone Terraform module that
deploys the central Kubernetes metrics hub: a TSDB (VictoriaMetrics `vmsingle`
or Mimir), vmagent, Grafana, Alertmanager/vmalert, kube-state-metrics and
node-exporter. It is licensed under the [MIT License](LICENSE).

Coding agents should also read [AGENTS.md](AGENTS.md); it contains the same
development loop plus the module's non-obvious implementation constraints.

## Requirements

- Terraform `>= 1.6` (CI currently uses Terraform `1.16.6`).
- Python 3 (used by the shared validation script to check dashboard JSON).
- No cluster credentials are needed for formatting, example validation or JSON
  checks.
- Optional: `pre-commit` for automatic commit checks, `tflint` for extra static
  analysis, and `terraform-docs` for documentation generation.

## This is a module, not a root stack

There is nothing to `apply` here. The module requires the caller to pass the
configured provider aliases `helm.cluster` and `kubernetes.cluster`. Because of
that, `terraform validate` at this repository's root cannot validate the module
standalone: it reports that the aliased provider configuration is missing.

Use the examples under `examples/` as validation roots. They configure the
providers and consume the module, so validating an example validates the module
as well.

## Development loop

Run the same checks as the PR pipeline:

```sh
./scripts/check.sh
```

That runs:

1. `terraform fmt -check -recursive`
2. `terraform test` against the mocked-provider tests in `tests/`
3. `terraform init -backend=false` (where needed) and `terraform validate` for
   every root under `examples/`
4. JSON syntax validation for every file under `dashboards/`

To iterate manually:

```sh
terraform fmt -recursive
terraform init -backend=false
terraform test
for ex in examples/*/; do
  terraform -chdir="$ex" init -backend=false -input=false
  terraform -chdir="$ex" validate
done
```

Do not run `terraform apply` from this repository. Test real deployments through
a consuming root stack.

## Commit hooks

The tracked hook and the pre-commit configuration both call
`scripts/check.sh`, so they stay in sync with CI.

Install either one:

```sh
# Option A: use the tracked hook directly
git config core.hooksPath .githooks

# Option B: use the pre-commit framework
pre-commit install
```

After installation, `scripts/check.sh` runs before each commit. The PR pipeline
runs the same script.

## Conventions

- `main.tf` contains the Terraform/provider requirements and shared locals.
  Keep the `configuration_aliases` declarations — consumers rely on
  `helm.cluster` and `kubernetes.cluster`. Do not add provider configurations
  inside the module.
- `variables.tf` and `outputs.tf` are the public interface. Give every input a
  description and validation where a value can be wrong. Changing, removing or
  re-defaulting a variable/output is a breaking change for consumers.
- `profiles/dev.tfvars`, `profiles/stg.tfvars` and `profiles/prod.tfvars` are
  intentionally tracked environment starting points. They contain non-secret
  sizing and behavioural settings only. Never put credentials or state there.
  The module `.gitignore` un-ignores `profiles/*.tfvars` for this reason; other
  `.tfvars` files remain ignored.
- Update `README.md` and the relevant `profiles/*.tfvars` when adding or
  changing environment-tunable inputs. The module reference in README.md is
  generated between `BEGIN_TF_DOCS` and `END_TF_DOCS`; regenerate it with:

  ```sh
  terraform-docs markdown table --output-file README.md --output-mode inject .
  ```

- Dashboards committed under `dashboards/` must be valid JSON and must be the
  core Kubernetes dashboards shipped with the module. Integration-specific
  dashboards (for example the cost-exporter dashboard) belong in the consuming
  stack and are passed through `additional_dashboards`.
- Rules and alerting changes must work for both TSDB backends. Remember that
  Mimir disables vmalert's remote-read state restore and omits the
  VictoriaMetrics-only series-limit rule; see `grafana.tf` (vmalert) and
  `rules.tf` (rule groups).
- Pin Helm charts deliberately. When changing a chart version, update the
  version in the README component table if applicable and validate all examples.
- Avoid rendering charts or changing cluster state with `kubectl`/`helm` as a
  way to make a temporary fix permanent; this module is applied through
  Terraform by its consumers.

## Tests

Native Terraform tests live in `tests/` and use mocked provider aliases, so
they plan without a cluster. They cover backend selection, the vmsingle PVC
lifecycle, Tailscale outputs and Ingresses, NetworkPolicies, and additional
dashboards. `scripts/check.sh` and CI run them on every change. Add or update
tests here whenever resource conditionals, outputs or validations change.

## Releasing

The module is published to the Terraform Registry as
`equinilet/metrics-hub/kubernetes`; published versions are semver git tags.
Before tagging:

1. Ensure the PR pipeline passes.
2. Update `README.md`, examples and profiles for the release.
3. Tag with semver, for example `v0.2.0`, and push the tag.

The Terraform Registry publishes the tagged module automatically.
