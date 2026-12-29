# Environment variable profiles

Short-name starting points for running `kubernetes_metrics_hub` in different
environments. Update them as deployments evolve.

| Profile | File | Current shape |
|---|---|---|
| dev | `dev.tfvars` | Local VictoriaMetrics vmsingle, 30Gi/14d, HDD storage class, no Tailscale exposure, no optional integration dashboards or application/autoscaler rules, vmsingle hourly/daily series limits. |
| stg | `stg.tfvars` | Mimir on Wasabi using staging-only prefixes in the shared `eqinilet-mimir` bucket, smaller tenant limits, per-metric/label caps, Tailscale exposure, observability-stg namespace. |
| prod | `prod.tfvars` | Matches the deployed central hub: Mimir on Wasabi with `blocks`/`ruler`/`alertmanager` prefixes, dedicated observability node pool, Tailscale exposure, full built-in rule set, tighter Mimir cardinality limits; the cost dashboard is supplied by the calling stack through `additional_dashboards`. |

## Secrets

These profiles intentionally contain no secrets. Supply separately, for example
through environment-specific tfvars files or `TF_VAR_*` environment variables:

- `grafana_admin_password`
- `slack_webhook_url`
- `mimir_s3_access_key_id` / `mimir_s3_secret_access_key` (when Mimir is enabled)

## Notes

- `cluster_name` and `storage_class` are environment/cluster specific. Change
  them when moving a profile to a different provider or cluster; for example a
  Civo production cluster uses `civo-volume`.
- `stg` reuses the production Wasabi bucket but has its own prefixes, so the
  existing Wasabi account's 1 TB minimum is shared. Use a separate bucket if
  staging isolation is required.
- `prod.tfvars` is a hub configuration profile, not the full root stack. Root
  credentials, cluster placement, and non-secret global settings still come
  from the calling Terraform configuration.
- All three profiles set `network_policies_enabled = true` and define the same
  `metric_drop_labels` starting set. Adjust `metric_drop_labels` together with
  the dashboards/rules your environment actually uses.
