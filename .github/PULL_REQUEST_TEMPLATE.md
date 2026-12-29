## What

<!-- Describe what this change does and why. Link any related issue. -->

## Type of change

- [ ] Bug fix
- [ ] New feature
- [ ] Documentation update
- [ ] Refactor / internal cleanup
- [ ] Breaking change (module interface: variables, outputs, defaults or
      resource lifecycle)

## Checklist

- [ ] `./scripts/check.sh` passes locally
- [ ] `terraform fmt -recursive` is clean
- [ ] Terraform tests pass (`terraform test`)
- [ ] Terraform examples validate
- [ ] Dashboard JSON files are valid (if changed)
- [ ] Public interface changes are reflected in `variables.tf` / `outputs.tf`
      and documented in `README.md`
- [ ] Behaviour or default changes are reflected in `README.md`
- [ ] Relevant entries in `profiles/*.tfvars` are updated for new or changed
      environment-tunable inputs
- [ ] If dashboards, rules, or alerting changed, the impact on both
      vmsingle and Mimir backends was considered
- [ ] No secrets, `.tfvars` containing credentials, Terraform state, or local
      plan files are included
- [ ] `AGENTS.md` and `CONTRIBUTING.md` remain accurate for this change

## Notes for reviewers

<!-- Anything non-obvious: chart pin, provider alias constraint, PVC lifecycle,
     upgrade/breaking migration notes, etc. -->
