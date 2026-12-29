#!/usr/bin/env bash
set -euo pipefail

# Terraform modules with provider configuration_aliases cannot be validated from
# the module root without a caller. Validate every example instead; each example
# configures the providers and consumes this module.
repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

echo "==> Checking Terraform formatting"
terraform fmt -check -recursive

echo "==> Running Terraform tests"
if [[ ! -d .terraform ]]; then
  terraform init -backend=false -input=false -no-color >/dev/null
fi
terraform test -no-color

echo "==> Validating Terraform examples"
for dir in examples/*/; do
  [[ -d "$dir" ]] || continue
  echo "    $dir"
  if [[ ! -d "$dir/.terraform" ]]; then
    terraform -chdir="$dir" init -backend=false -input=false -no-color >/dev/null
  fi
  terraform -chdir="$dir" validate -no-color
done

echo "==> Checking dashboard JSON"
python3 - <<'PY'
import json
import pathlib
import sys

files = sorted(pathlib.Path("dashboards").glob("*.json"))
if not files:
    sys.exit("no dashboard JSON files found")

for path in files:
    try:
        json.loads(path.read_text())
    except json.JSONDecodeError as exc:
        sys.exit(f"{path}: {exc}")

print(f"    {len(files)} dashboard JSON files valid")
PY
