# Examples

These directories are minimal consumer roots for the module. Each configures the
`helm` and `kubernetes` providers and passes the required `helm.cluster` and
`kubernetes.cluster` aliases. They are also used by `scripts/check.sh` and CI as
Terraform validation fixtures.

| Example | Backend | Tailscale | Purpose |
|---|---|---|---|
| [`minimal-non-tailscale/`](minimal-non-tailscale/) | VictoriaMetrics `vmsingle` | No | Smallest in-cluster deployment with a local PVC |
| [`tailscale/`](tailscale/) | VictoriaMetrics `vmsingle` | Yes | HTTPS Ingress exposure for Grafana and the TSDB |
| [`mimir-wasabi/`](mimir-wasabi/) | Mimir | No | S3-compatible object storage with Wasabi-style configuration |

All examples require caller inputs for the storage class, cluster label and
sensitive values such as the Grafana admin password. Supply them through
environment-specific `.tfvars` or `TF_VAR_*` variables; do not commit secret
values.

## Validate locally

From the repository root:

```sh
./scripts/check.sh
```

Or validate one example directly:

```sh
terraform -chdir=examples/minimal-non-tailscale init -backend=false
terraform -chdir=examples/minimal-non-tailscale validate
```

`terraform validate` does not contact a cluster. These examples are not a
production root stack; use a separate consuming configuration with real state
and credentials for `apply`.
