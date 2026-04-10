locals {
  # ---------------------------------------------------------------------------
  # Per-node network-config v2 (netplan format).
  # Uploaded as the NoCloud network-data file via network_data_file_id so
  # cloud-init writes /etc/netplan/50-cloud-init.yaml directly on first boot.
  # Each interface is matched by its deterministic MAC (from _node_macs),
  # making us immune to Ubuntu's predictable interface renaming.
  # accept-ra and dhcp6 are explicitly disabled on every interface.
  # ---------------------------------------------------------------------------
  _node_netplan = {
    for name, node in local.node_map : name => yamlencode({
      network = {
        version = 2
        ethernets = {
          for idx, iface in node.interfaces : iface.name => merge(
            {
              match       = { macaddress = local._node_macs[name][tostring(idx)] }
              "set-name"  = iface.name
              dhcp4       = iface.dhcp
              dhcp6       = false
              "accept-ra" = false
            },
            # Static address / route / DNS — only when not DHCP
            !iface.dhcp && length(iface.addresses) > 0 ? { addresses = iface.addresses } : {},
            !iface.dhcp && length(iface.routes) > 0 ? {
              routes = [for r in iface.routes : {
                to  = r.to == "default" ? (strcontains(r.via, ":") ? "::/0" : "0.0.0.0/0") : r.to
                via = r.via
              }]
            } : {},
            !iface.dhcp && anytrue([for r in iface.routes : r.to == "default"]) ? {
              nameservers = merge(
                { addresses = local.cfg.ipam.dns.nameservers },
                try(local.cfg.ipam.dns.domain, null) != null ? { search = [local.cfg.ipam.dns.domain] } : {}
              )
            } : {},
          )
        }
      }
    })
  }

  # ---------------------------------------------------------------------------
  # Per-node cloud-init user-data
  # ---------------------------------------------------------------------------
  cloudinit_configs = {
    for name, node in local.node_map : name => format(
      "#cloud-config\n%s",
      yamlencode({
        hostname         = name
        manage_etc_hosts = true

        users = [
          {
            name                = "ubuntu"
            lock_passwd         = true
            ssh_authorized_keys = local.vm_template.ssh_authorized_keys
            sudo                = "ALL=(ALL) NOPASSWD:ALL"
            shell               = "/bin/bash"
          }
        ]

        packages = [
          "qemu-guest-agent",
          "nvme-cli",
          "open-iscsi",
          "nfs-common",
          "unattended-upgrades",
        ]
        package_update = true

        ntp = {
          enabled = true
          servers = local.vm_template.ntp_servers
        }

        write_files = [
          # Enables NVMeoF (tcp and rdma)
          {
            path        = "/etc/modules-load.d/nvme.conf"
            permissions = "0644"
            content     = "nvme-tcp\nnvme-rdma\n"
          },
          # Kubernetes inotify limits (sysctl)
          {
            path        = "/etc/sysctl.d/99-kubernetes-inotify.conf"
            permissions = "0644"
            content     = "fs.inotify.max_user_watches=1048576\nfs.inotify.max_user_instances=65536\n"
          },
        ]

        runcmd = [
          # Install the linux-modules-extra package (needed for NVMeoF)
          "apt-get install -y linux-modules-extra-$(uname -r)",
          # Load the NVMeoF kernel modules
          "modprobe nvme-tcp",
          "modprobe nvme-rdma",
          "systemctl disable --now multipathd",
          "systemctl mask multipathd",
          "systemctl enable --now qemu-guest-agent",
          "systemctl enable --now open-iscsi",
          "systemctl enable --now unattended-upgrades",
          # Kubernetes inotify limits (sysctl)
          "sysctl -p /etc/sysctl.d/99-kubernetes-inotify.conf",
        ]
      })
    )
  }
}

# Upload each node's cloud-init user-data as a Proxmox snippet
resource "proxmox_virtual_environment_file" "cloudinit" {
  for_each = local.node_map

  node_name    = each.value.proxmox_node
  datastore_id = each.value.snippets_datastore
  content_type = "snippets"

  source_raw {
    file_name = "${each.key}-userdata.yaml"
    data      = local.cloudinit_configs[each.key]
  }
}

# Upload each node's network-config v2 as a Proxmox snippet.
# Referenced by network_data_file_id in vms.tf, which makes Proxmox serve it
# as the NoCloud network-data file. cloud-init writes the MAC-based netplan to
# /etc/netplan/50-cloud-init.yaml on first boot with accept-ra disabled.
resource "proxmox_virtual_environment_file" "network_data" {
  for_each = local.node_map

  node_name    = each.value.proxmox_node
  datastore_id = each.value.snippets_datastore
  content_type = "snippets"

  source_raw {
    file_name = "${each.key}-networkdata.yaml"
    data      = local._node_netplan[each.key]
  }
}
