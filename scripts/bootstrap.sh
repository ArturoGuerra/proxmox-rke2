#!/usr/bin/env bash
# bootstrap.sh — run the lablabs.rke2 Ansible role across all nodes
# Usage: ./scripts/bootstrap.sh [extra ansible-playbook args...]
#
# The role is expected at one of:
#   ~/.ansible/roles/lablabs.rke2          (ansible-galaxy install)
#   /etc/ansible/roles/lablabs.rke2
#
# Install with: ansible-galaxy role install lablabs.rke2
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
INV="$REPO_ROOT/ansible/inventory/hosts.yaml"
export ANSIBLE_CONFIG="$REPO_ROOT/ansible/ansible.cfg"

if [[ ! -f "$INV" ]]; then
  echo "ERROR: $INV not found. Run 'make apply' first." >&2
  exit 1
fi

# Locate the lablabs.rke2 site.yml
ROLE_PATHS=(
  "$HOME/.ansible/roles/lablabs.rke2"
  "/etc/ansible/roles/lablabs.rke2"
  "/usr/share/ansible/roles/lablabs.rke2"
)
ROLE_DIR=""
for p in "${ROLE_PATHS[@]}"; do
  if [[ -d "$p" ]]; then
    ROLE_DIR="$p"
    break
  fi
done

if [[ -z "$ROLE_DIR" ]]; then
  echo "ERROR: lablabs.rke2 role not found. Install with:" >&2
  echo "  ansible-galaxy role install lablabs.rke2" >&2
  exit 1
fi

PLAYBOOK="$ROLE_DIR/site.yml"
if [[ ! -f "$PLAYBOOK" ]]; then
  # Fall back to a simple inline playbook if site.yml doesn't exist at role root
  PLAYBOOK="$REPO_ROOT/ansible/rke2.yml"
  if [[ ! -f "$PLAYBOOK" ]]; then
    mkdir -p "$REPO_ROOT/ansible"
    cat > "$PLAYBOOK" <<'YAML'
---
- hosts: rke2_servers:rke2_agents
  gather_facts: true
  roles:
    - role: lablabs.rke2
YAML
    echo "    created $PLAYBOOK"
  fi
fi

echo "==> Running lablabs.rke2 Ansible playbook"
echo "    inventory : $INV"
echo "    playbook  : $PLAYBOOK"
echo ""

ansible-playbook \
  -i "$INV" \
  "$PLAYBOOK" \
  "$@"

echo ""
echo "Done. Next step: make kubeconfig"
