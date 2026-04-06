locals {
  # ---------------------------------------------------------------------------
  # Resolve paths (path.module can't be used in variable defaults)
  # ---------------------------------------------------------------------------
  cluster_config_file = coalesce(var.cluster_config_file, "${path.module}/../cluster.yaml")

  # ---------------------------------------------------------------------------
  # Parse cluster.yaml
  # ---------------------------------------------------------------------------
  cfg = yamldecode(file(local.cluster_config_file))

  cluster = local.cfg.cluster
  proxmox = local.cfg.proxmox
  vm_template = local.cfg.vm_template
  nodes   = local.cfg.nodes
  k8s = local.cfg.kubernetes

  # Unique set of Proxmox nodes that host VMs — one image download per node.
  _vm_nodes = toset([for n in local.nodes : n.proxmox_node])

  # ---------------------------------------------------------------------------
  # Compute a deterministic name for each node from its role, features, and
  # position (by vm_id) among nodes with the same role+feature combination.
  #
  # Controlplane: <cluster>-controlplane[-<feature>...]-<index:02d>
  # Worker:       <cluster>-worker-<size>[-<feature>...]-<index:02d>
  # Example: terminus-controlplane-01, terminus-worker-large-01, terminus-worker-large-nvidia-01
  # ---------------------------------------------------------------------------
  _node_names = {
    for n in local.nodes : n.vm_id => (
      n.role == "controlplane"
      ? format(
          "%s-controlplane-%s%02d",
          local.cluster.name,
          length(try(n.features, [])) > 0 ? "${join("-", sort(try(n.features, [])))}-" : "",
          length([
            for other in local.nodes :
            other if other.role == n.role &&
            toset(try(other.features, [])) == toset(try(n.features, [])) &&
            other.vm_id < n.vm_id
          ]) + 1
        )
      : format(
          "%s-worker-%s-%s%02d",
          local.cluster.name,
          n.size,
          length(try(n.features, [])) > 0 ? "${join("-", sort(try(n.features, [])))}-" : "",
          length([
            for other in local.nodes :
            other if other.role == n.role &&
            other.size == n.size &&
            toset(try(other.features, [])) == toset(try(n.features, [])) &&
            other.vm_id < n.vm_id
          ]) + 1
        )
    )
  }

  # ---------------------------------------------------------------------------
  # Pass 1 — resolve interfaces per node.
  # All addressing comes from IPAM (ipam.tf). Each interface must declare
  # `ipam: <pool_name>`. The allocation key is "<vm_id>:<iface_name>".
  # try() guards against missing ipam field — validations.tf catches that case
  # with a clear error message before Terraform aborts with an index failure.
  # ---------------------------------------------------------------------------
  _resolved_interfaces = {
    for n in local.nodes : local._node_names[n.vm_id] => [
      for iface in try(n.interfaces, []) : merge(iface, {
        dhcp      = try(local.ipam_allocations["${n.vm_id}:${iface.name}"].dhcp, false)
        addresses = try(local.ipam_allocations["${n.vm_id}:${iface.name}"].addresses, [])
        routes    = try(local.ipam_allocations["${n.vm_id}:${iface.name}"].routes, [])
      })
    ]
  }

  # ---------------------------------------------------------------------------
  # Pass 2 — node map keyed by generated name for for_each.
  # All optional fields are normalised here so downstream resources never
  # encounter null/missing attributes.
  # ---------------------------------------------------------------------------
  node_map = {
    for n in local.nodes : local._node_names[n.vm_id] => merge(n, {
      name               = local._node_names[n.vm_id]
      proxmox_node       = n.proxmox_node
      datastore          = n.datastore
      snippets_datastore = n.snippets_datastore
      features           = try(n.features, [])
      hostpci            = try(n.hostpci, [])
      interfaces         = local._resolved_interfaces[local._node_names[n.vm_id]]
      # Compute resources: explicit values override the named size.
      cpu_cores    = try(n.cpu_cores, local.cfg.sizes[n.size].cpu_cores)
      memory_mb    = try(n.memory_mb, local.cfg.sizes[n.size].memory_mb)
      disk_gb      = try(n.disk_gb, local.cfg.sizes[n.size].disk_gb)
      balloon_mb   = try(n.balloon_mb, try(local.cfg.sizes[n.size].balloon_mb, try(n.memory_mb, local.cfg.sizes[n.size].memory_mb)))
      ansible_host = try(n.ansible_host, split("/", local._resolved_interfaces[local._node_names[n.vm_id]][0].addresses[0])[0])
      # node_label / node_taint: explicit per-node values (override global for this node).
      # node_label+ / node_taint+: append to global via RKE2's native + config key mechanism.
      node_label        = try(n.node_label, [])
      node_label_append = try(n["node_label+"], [])
      node_taint        = try(n.node_taint, [])
      node_taint_append = try(n["node_taint+"], [])
      # kubelet_arg: extra kubelet args for this node only (appended to global kubelet_args).
      kubelet_arg       = try(n.kubelet_arg, [])
    })
  }

  # ---------------------------------------------------------------------------
  # Deterministic MAC addresses — one per interface, keyed by interface
  # index string to align with network_device.key in vms.tf.
  # Format: <mac_prefix>:HI:LO:IDX  (HI:LO = vm_id big-endian, IDX = NIC slot)
  # mac_prefix comes from proxmox.mac_prefix in cluster.yaml (3-octet Proxmox OUI).
  # Used by both the Proxmox NIC config (vms.tf) and the netplan match stanza
  # (cloudinit.tf) so we know the MAC at plan time without chicken-and-egg issues.
  # ---------------------------------------------------------------------------
  _node_macs = {
    for name, node in local.node_map : name => {
      for idx, iface in node.interfaces : tostring(idx) =>
      format("%s:%02x:%02x:%02x",
        lower(local.proxmox.mac_prefix),
        floor(node.vm_id / 256) % 256,
        node.vm_id % 256,
        idx,
      )
    }
  }

  # ---------------------------------------------------------------------------
  # Node role splits — used for both inventory generation and validations
  # ---------------------------------------------------------------------------
  controlplane_nodes = {
    for name, node in local.node_map : name => node
    if node.role == "controlplane"
  }

  worker_nodes = {
    for name, node in local.node_map : name => node
    if node.role != "controlplane"
  }

  # First control-plane node (sorted for determinism) — RKE2 cluster-init target
  first_controlplane_name = sort(keys(local.controlplane_nodes))[0]
  first_controlplane_node = local.controlplane_nodes[local.first_controlplane_name]

  # ---------------------------------------------------------------------------
  # RKE2 / lablabs.rke2 computed values
  # ---------------------------------------------------------------------------

  # ha_mode defaults to true for backwards compatibility.
  rke2_kubevip_enabled = try(local.k8s.ha_mode, true)

  # TLS SANs: include VIP only when HA mode is enabled; merge user-supplied extras.
  rke2_tls_san = distinct(concat(
    local.rke2_kubevip_enabled ? [local.k8s.api_vip] : [],
    try(local.k8s.tls_san, []),
  ))

  # Interface kube-vip will bind on — first interface of the first controlplane node.
  # Only meaningful when HA mode is enabled.
  rke2_kube_vip_iface = local.rke2_kubevip_enabled ? local.first_controlplane_node.interfaces[0].name : ""


  rke2_node_ips = {
    for name, node in local.node_map : name => join(",", [
      for addr in node.interfaces[0].addresses : split("/", addr)[0]
    ])
  }

  # kube-dns ClusterIP: always the 10th host in the IPv4 service CIDR.
  _v4_service_cidr = [
    for cidr in split(",", local.k8s.service_cidr) : trimspace(cidr)
    if !strcontains(trimspace(cidr), ":")
  ][0]
  kube_dns_ip = cidrhost(local._v4_service_cidr, 10)
}
