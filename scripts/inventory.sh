#!/usr/bin/env bash
# inventory.sh — extract Ansible inventory from Terraform outputs
# Usage: ./scripts/inventory.sh
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TF_DIR="$REPO_ROOT/tofu"
INV_DIR="$REPO_ROOT/ansible/inventory"
MANIFESTS_DIR="$REPO_ROOT/ansible/manifests"

cd "$TF_DIR"

# Re-evaluate outputs from current templates without changing any resources.
# This ensures templatefile() changes (e.g. hosts.yaml.tpl, rke2_vars.yml.tpl)
# are reflected in the extracted inventory without a full re-apply.
echo "==> Refreshing Terraform outputs"
tofu apply -refresh-only -auto-approve -compact-warnings

echo "==> Extracting Ansible inventory from Terraform outputs"

mkdir -p "$INV_DIR/group_vars/all" "$MANIFESTS_DIR"

tofu output -raw hosts_yaml > "$INV_DIR/hosts.yaml"
echo "    wrote $INV_DIR/hosts.yaml"

# rke2_vars contains the cluster token — file permissions are restricted
tofu output -raw rke2_vars > "$INV_DIR/group_vars/all/rke2.yml"
chmod 600 "$INV_DIR/group_vars/all/rke2.yml"
echo "    wrote $INV_DIR/group_vars/all/rke2.yml (mode 600)"

# HelmChart manifests — written only when the component is enabled
_extract_manifest() {
  local output_name="$1" dest="$2"
  local content
  content=$(tofu output -raw "$output_name" 2>/dev/null || true)
  if [[ -n "$content" ]]; then
    echo "$content" > "$dest"
    chmod 600 "$dest"
    echo "    wrote $dest (mode 600)"
  else
    rm -f "$dest"
  fi
}

_extract_manifest kured_manifest                  "$MANIFESTS_DIR/kured.yaml"
_extract_manifest nodelocaldns_manifest            "$MANIFESTS_DIR/nodelocaldns.yaml"
_extract_manifest node_problem_detector_manifest   "$MANIFESTS_DIR/node-problem-detector.yaml"

echo ""
echo "Done. Next step: make bootstrap"
