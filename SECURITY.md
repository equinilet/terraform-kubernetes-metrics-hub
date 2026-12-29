# Security Policy

## Reporting a vulnerability

Please report security issues privately rather than opening a public issue. Use
GitHub's **Security → Report a vulnerability** flow on this repository, or
contact a maintainer directly.

Include:

- a description of the issue and its impact
- steps to reproduce, or the affected configuration/resource
- your suggested fix, if you have one

We aim to acknowledge a report within a few days and to fix confirmed issues
promptly.

## Scope

- This module deploys workloads into a caller-provided Kubernetes cluster. The
  caller owns the cluster, provider credentials and Terraform state.
- The module accepts sensitive inputs (`grafana_admin_password`,
  `mimir_s3_access_key_id`, `mimir_s3_secret_access_key` and
  `slack_webhook_url`). They are marked sensitive where applicable and stored in
  Kubernetes Secrets, but Terraform state and plan files can still contain them.
  Keep state encrypted and access-controlled, and never commit state or
  credentials.
- The module stores the Grafana admin password and Mimir S3 credentials in
  Kubernetes Secrets, not as plain values in Helm release metadata.
- External object-storage TLS verification is on by default
  (`mimir_s3_insecure = false`, `mimir_s3_tls_insecure_skip_verify = false`).
  Do not disable it for production storage.
- NetworkPolicies are optional (`network_policies_enabled = false` by default)
  and require a CNI that enforces them. The committed profiles enable them; the
  caller remains responsible for validating the chosen CIDRs and CNI behavior.
- The Grafana dashboard sidecar relaxes Python's strict X.509 validation for the
  Kubernetes API server CA (not certificate verification itself). This is
  documented in `grafana.tf` and `AGENTS.md`; changing it should be treated as a
  security-sensitive change.

## Supported versions

The latest released tag is supported. Older tags receive fixes only when a
vulnerability is severe and practical to backport.
