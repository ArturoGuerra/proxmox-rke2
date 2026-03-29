#!/usr/bin/env bash
# apply.sh — initialise and apply Terraform
# Usage: ./scripts/apply.sh [--plan-only]
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TF_DIR="$REPO_ROOT/tofu"

if [[ ! -f "$REPO_ROOT/cluster.yaml" ]]; then
  echo "ERROR: cluster.yaml not found. Copy cluster.yaml.example and fill it in." >&2
  exit 1
fi

if [[ ! -f "$TF_DIR/secrets.auto.tfvars" ]]; then
  echo "ERROR: tofu/secrets.auto.tfvars not found. Copy secrets.auto.tfvars.example and fill it in." >&2
  exit 1
fi

cd "$TF_DIR"

echo "==> tofu init"
tofu init -upgrade

echo "==> tofu plan"
tofu plan -out=tfplan

if [[ "${1:-}" == "--plan-only" ]]; then
  echo "Plan saved to tofu/tfplan. Run 'tofu apply tfplan' to apply."
  exit 0
fi

echo "==> tofu apply"
tofu apply tfplan
rm -f tfplan

echo ""
"$REPO_ROOT/scripts/inventory.sh"
