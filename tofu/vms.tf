resource "proxmox_virtual_environment_vm" "nodes" {
  for_each = local.node_map

  vm_id         = each.value.vm_id
  name          = each.key
  description   = "Kubernetes ${each.value.role} node managed by Terraform"
  node_name     = each.value.proxmox_node
  tags          = concat([each.value.role, "kubernetes", local.cluster.name], each.value.features)
  scsi_hardware = "virtio-scsi-single"

  cpu {
    cores = each.value.cpu_cores
    type  = "host"
  }

  memory {
    dedicated = each.value.memory_mb
    floating  = each.value.balloon_mb
  }

  # Import the Ubuntu image from this node's local download into the VM disk.
  # file_id is in ignore_changes so existing VMs are never re-imported when the
  # image URL is updated in cluster.yaml — only newly created VMs pick up the
  # newer image.
  disk {
    datastore_id = each.value.datastore
    interface    = "scsi0"
    import_from  = proxmox_virtual_environment_download_file.ubuntu_image[each.value.proxmox_node].id
    size         = each.value.disk_gb
    iothread     = true
    discard      = "on"
    ssd          = true
  }

  # One virtio NIC per interface, in declaration order.
  dynamic "network_device" {
    for_each = { for idx, iface in each.value.interfaces : tostring(idx) => iface }
    content {
      bridge      = network_device.value.bridge
      model       = "virtio"
      firewall    = false
      vlan_id     = try(network_device.value.vlan_id, null)
      mac_address = upper(local._node_macs[each.key][network_device.key])
    }
  }

  # SR-IOV VFs via Proxmox resource mappings (optional per node)
  dynamic "hostpci" {
    for_each = { for idx, v in each.value.hostpci : idx => v }
    content {
      device  = "hostpci${hostpci.key}"
      mapping = hostpci.value.mapping
      pcie    = try(hostpci.value.pcie, true)
      rombar  = try(hostpci.value.rombar, true)
    }
  }

  # Cloud-init: user-data carries cloud-config (users, packages, runcmd).
  # network-data carries the MAC-based netplan (network-config v2); cloud-init
  # writes it to /etc/netplan/50-cloud-init.yaml on first boot with accept-ra
  # disabled. ip_config blocks are absent — they conflict with
  # network_data_file_id. Note: Proxmox UI will not show IP addresses for VMs.
  initialization {
    datastore_id         = each.value.snippets_datastore
    user_data_file_id    = proxmox_virtual_environment_file.cloudinit[each.key].id
    network_data_file_id = proxmox_virtual_environment_file.network_data[each.key].id
  }

  agent {
    enabled = true
    trim    = true
    type    = "virtio"
  }

  bios    = "ovmf"
  machine = "q35"

  efi_disk {
    datastore_id = each.value.datastore
    type         = "4m"
  }

  serial_device {
    device = "socket"
  }

  vga {
    type   = "serial0"
    memory = 16
  }

  operating_system {
    type = "l26"
  }

  started  = true
  on_boot  = true
  template = false

  lifecycle {
    # disk: proxmox-csi attaches/detaches PVC disks at runtime — Terraform must
    # not interfere. Also covers disk[0].import_from (image re-import guard).
    # initialization: cloud-init runs once on first boot; structural changes
    # (network_data, user_data, ip_config, etc.) must not trigger VM recreation.
    ignore_changes = [
      disk,
      initialization,
    ]
  }
}
