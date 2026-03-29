#!/usr/bin/env bash
# kubeconfig.sh — fetch kubeconfig from the first control-plane node
# Usage: ./scripts/kubeconfig.sh [--output path/to/kubeconfig.yaml]
#
# Requires: python3, ssh
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TF_DIR="$REPO_ROOT/tofu"
INV="$REPO_ROOT/ansible/inventory/hosts.yaml"
OUTPUT="${2:-$REPO_ROOT/kubeconfig.yaml}"

if [[ "${1:-}" == "--output" ]]; then
  OUTPUT="${2:?--output requires a path argument}"
fi

if [[ ! -f "$INV" ]]; then
  echo "ERROR: $INV not found. Run ./scripts/inventory.sh first." >&2
  exit 1
fi

if [[ ! -f "$REPO_ROOT/cluster.yaml" ]]; then
  echo "ERROR: cluster.yaml not found." >&2
  exit 1
fi

# Parse the first rke2_server's ansible_host, api_vip, and cluster name
read -r FIRST_CP_HOST API_VIP CLUSTER_NAME < <(python3 - "$INV" "$REPO_ROOT/cluster.yaml" <<'EOF'
import sys, yaml

inv_path, cluster_path = sys.argv[1], sys.argv[2]

with open(inv_path) as f:
    inv = yaml.safe_load(f)

servers = inv["all"]["children"]["rke2_servers"]["hosts"]
first_cp = sorted(servers.keys())[0]
ansible_host = inv["all"]["hosts"][first_cp]["ansible_host"]

with open(cluster_path) as f:
    cfg = yaml.safe_load(f)

ha_mode = cfg["kubernetes"].get("ha_mode", True)
api_vip = cfg["kubernetes"].get("api_vip") if ha_mode else None
cluster_name = cfg["cluster"]["name"]

print(ansible_host, api_vip or ansible_host, cluster_name)
EOF
)

# Determine SSH key from inventory group_vars
RKE2_VARS="$REPO_ROOT/ansible/inventory/group_vars/all/rke2.yml"
SSH_KEY=""
if [[ -f "$RKE2_VARS" ]]; then
  SSH_KEY=$(python3 -c "
import yaml
with open('$RKE2_VARS') as f:
    v = yaml.safe_load(f)
print(v.get('ansible_ssh_private_key_file', ''))
" | sed "s|~|$HOME|g")
fi

SSH_OPTS=(-o StrictHostKeyChecking=no -o BatchMode=yes)
if [[ -n "$SSH_KEY" && -f "$SSH_KEY" ]]; then
  SSH_OPTS+=(-i "$SSH_KEY")
fi

echo "==> Fetching kubeconfig from $FIRST_CP_HOST (VIP: $API_VIP, cluster: $CLUSTER_NAME)"

ssh "${SSH_OPTS[@]}" "ubuntu@$FIRST_CP_HOST" \
  "sudo cat /etc/rancher/rke2/rke2.yaml" \
  | sed "s|server: https://\[[^]]*\]:6443|server: https://$API_VIP:6443|g" \
  | sed "s|server: https://[0-9.]*:6443|server: https://$API_VIP:6443|g" \
  | sed "s/name: default/name: $CLUSTER_NAME/g" \
  | sed "s/cluster: default/cluster: $CLUSTER_NAME/g" \
  | sed "s/user: default/user: $CLUSTER_NAME/g" \
  | sed "s/current-context: default/current-context: $CLUSTER_NAME/g" \
  > "$OUTPUT"

chmod 600 "$OUTPUT"

echo "    wrote $OUTPUT (mode 600)"
echo ""
echo "  export KUBECONFIG=$OUTPUT"
echo "  kubectl get nodes"
echo ""
echo "Next step: make manifests"
