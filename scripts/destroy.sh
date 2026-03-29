#!/usr/bin/env bash
# destroy.sh — destroy all Terraform-managed infrastructure
# Usage: ./scripts/destroy.sh
#
# Prompts for confirmation before proceeding.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TF_DIR="$REPO_ROOT/tofu"

cd "$TF_DIR"

echo "WARNING: This will destroy all VMs and Proxmox resources managed by Terraform."
echo "Cluster state, node data, and persistent volumes will be permanently lost."
echo ""
read -rp "Type the cluster name to confirm: " CONFIRM

CLUSTER_NAME=$(python3 -c "
import yaml
with open('$REPO_ROOT/cluster.yaml') as f:
    c = yaml.safe_load(f)
print(c['cluster']['name'])
")

if [[ "$CONFIRM" != "$CLUSTER_NAME" ]]; then
  echo "Confirmation did not match cluster name '$CLUSTER_NAME'. Aborting." >&2
  exit 1
fi

echo ""
echo "==> tofu destroy"
tofu destroy
