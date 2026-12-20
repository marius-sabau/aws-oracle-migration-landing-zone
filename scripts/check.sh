#!/usr/bin/env bash
# Runs every check that needs no AWS account: formatting, validation, plan tests
# against a mocked provider, and (if installed) a checkov policy scan.
set -euo pipefail
cd "$(dirname "$0")/.."

terraform fmt -recursive -check

for dir in modules/* stacks/*; do
  echo "== ${dir}"
  terraform -chdir="${dir}" init -backend=false -input=false >/dev/null
  terraform -chdir="${dir}" validate -no-color
  if [ -d "${dir}/tests" ]; then
    terraform -chdir="${dir}" test -no-color
  fi
done

if command -v checkov >/dev/null; then
  checkov -d . --framework terraform --compact --quiet
else
  echo "checkov not installed; skipping the policy scan (pip install checkov)"
fi
