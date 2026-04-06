# Pre-flight configuration checks — evaluated at plan time before any resource
# is created or modified.  Catching misconfigurations here produces a clear,
# actionable error rather than a cryptic index/null failure deep in a resource.

resource "terraform_data" "validate_config" {
  lifecycle {
    # 1. Every node must have at least one interface defined.
    precondition {
      condition = alltrue([
        for n in local.nodes : length(try(n.interfaces, [])) > 0
      ])
      error_message = "Every node in cluster.yaml must have at least one entry under interfaces:."
    }

    # 2. Every node must have proxmox_node, datastore, and snippets_datastore.
    #    These are not global — each VM must be explicitly placed.
    precondition {
      condition = alltrue([
        for n in local.nodes :
        try(n.proxmox_node, "") != "" && try(n.datastore, "") != "" && try(n.snippets_datastore, "") != ""
      ])
      error_message = "Every node in cluster.yaml must specify proxmox_node, datastore, and snippets_datastore."
    }

    # 3. Every node must have compute resources — either a valid named size or
    #    explicit cpu_cores + memory_mb + disk_gb (which override size values).
    precondition {
      condition = alltrue([
        for n in local.nodes :
        (try(n.size, null) != null && contains(keys(try(local.cfg.sizes, {})), n.size)) ||
        (try(n.cpu_cores, null) != null && try(n.memory_mb, null) != null && try(n.disk_gb, null) != null)
      ])
      error_message = "Every node must have compute resources defined. Set size: <name> to use a named size (small/medium/large), or set cpu_cores, memory_mb, and disk_gb explicitly."
    }

    # 4. Controlplane nodes must resolve at least one IPv6 address across their interfaces.
    #    Required for dual-stack RKE2 — both stacks must be reachable on control-plane nodes.
    #    Both explicit addresses and deterministic IPAM (local provider) satisfy this.
    precondition {
      condition = alltrue([
        for _, node in local.controlplane_nodes :
        anytrue([
          for iface in node.interfaces :
          anytrue([for addr in iface.addresses : strcontains(addr, ":")])
        ])
      ])
      error_message = "All controlplane nodes must have at least one IPv6 address (via an IPAM pool that provides IPv6)."
    }

    # 5. Every interface must declare an ipam pool — direct addresses/routes
    #    are not supported. Use provider: local for static or provider: dhcp.
    precondition {
      condition = alltrue(flatten([
        for n in local.nodes : [
          for iface in try(n.interfaces, []) :
          try(iface.ipam, null) != null
        ]
      ]))
      error_message = "Every interface must have an ipam field referencing a pool. Direct addresses/routes are not supported — use provider: local for static assignment or provider: dhcp for DHCP."
    }

    # 6. Interface names must be unique within a node (duplicate names would
    #    generate conflicting netplan config and Proxmox NIC indices).
    precondition {
      condition = alltrue([
        for n in local.nodes :
        length(try(n.interfaces, [])) == length(toset([for iface in try(n.interfaces, []) : iface.name]))
      ])
      error_message = "Interface names must be unique within each node. Found duplicate interface names in cluster.yaml."
    }

    # 7. Every interface must declare a bridge — SR-IOV VF passthrough is not supported.
    precondition {
      condition = alltrue(flatten([
        for n in local.nodes : [
          for iface in try(n.interfaces, []) :
          try(iface.bridge, null) != null
        ]
      ]))
      error_message = "Every interface must have a bridge field (e.g. bridge: vmbr0). SR-IOV VF passthrough is not supported."
    }

    # 8. api_vip is required and non-empty when ha_mode is true (or omitted).
    precondition {
      condition     = !local.rke2_kubevip_enabled || try(local.k8s.api_vip, "") != ""
      error_message = "kubernetes.api_vip is required and must be non-empty when ha_mode is true (or omitted)."
    }

    # 9. CNI must be a supported RKE2 value.
    precondition {
      condition = contains(
        ["flannel", "canal", "calico", "cilium", "multus", "none"],
        try(local.k8s.cni, "canal")
      )
      error_message = "kubernetes.cni must be one of: flannel, canal, calico, cilium, multus, none."
    }
  }
}
