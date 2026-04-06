# proxmox-rke2

Deploys an HA RKE2 Kubernetes cluster on Proxmox VE using OpenTofu and Ansible.

**Stack:**
- **OpenTofu** (`bpg/proxmox`) — provisions Ubuntu 24.04 VMs, cloud-init snippets, Proxmox RBAC for CCM
- **cloud-init** — first-boot OS config: netplan networking, NTP, SSH keys, packages
- **Ansible** ([lablabs.rke2](https://github.com/lablabs/ansible-role-rke2)) — installs and bootstraps RKE2 across all nodes
- **kube-vip** — floating VIP for the HA control-plane API server (ARP mode)
- **RKE2 helm-controller** — deploys cluster apps via `HelmChart` CRDs placed in `/var/lib/rancher/rke2/server/manifests/`
- **Proxmox CCM** ([sergelogvinov](https://github.com/sergelogvinov/proxmox-cloud-controller-manager)) — node topology sync via QEMU guest agent
- **kured** ([kubereboot](https://github.com/kubereboot/kured)) — safe automatic reboots when unattended-upgrades flags a kernel update

`cluster.yaml` is the single source of truth. OpenTofu reads it, provisions VMs, and generates the Ansible inventory.

---

## Prerequisites

| Tool | Purpose |
|---|---|
| `tofu` >= 1.9 | Infrastructure provisioning |
| `ansible` >= 2.15 | RKE2 cluster bootstrap |
| `kubectl` | Cluster verification |
| `python3` + `pyyaml` | Inventory and kubeconfig scripts |

```bash
ansible-galaxy role install lablabs.rke2
```

**Proxmox requirements:**
- Proxmox VE 8.x
- Storage with **Images** content type (Ubuntu cloud image download)
- Storage with **Snippets** content type (cloud-init snippets, typically `local`)

### Proxmox API user and token

```bash
pveum role add TerraformRole \
  -privs "VM.Allocate VM.Clone VM.Config.CDROM VM.Config.CPU VM.Config.Cloudinit \
          VM.Config.Disk VM.Config.HWType VM.Config.Memory VM.Config.Network \
          VM.Config.Options VM.Monitor VM.Audit VM.PowerMgmt \
          Datastore.AllocateSpace Datastore.Audit SDN.Use \
          Sys.Audit Sys.Console Sys.Modify Pool.Allocate"

pveum user add terraform@pve
pveum aclmod / -user terraform@pve -role TerraformRole
pveum user tokenadd terraform@pve terraform --privsep=0
```

---

## Quick start

```bash
cp cluster.yaml.example cluster.yaml
# edit cluster.yaml — set cluster name, Proxmox endpoint, SSH keys, nodes, IPAM

cp tofu/secrets.auto.tfvars.example tofu/secrets.auto.tfvars
# edit secrets.auto.tfvars — set Proxmox API token and SSH key path

make        # full deploy end-to-end
```

That's it. `make` runs `apply → bootstrap → kubeconfig → manifests` in sequence.

### Make targets

```
make plan       tofu plan — review changes before applying
make apply      tofu apply + extract Ansible inventory + generate HelmChart manifests
make inventory  re-extract inventory and manifests without re-applying
make bootstrap  run lablabs.rke2 Ansible role across all nodes
make kubeconfig fetch kubeconfig from first CP node → kubeconfig.yaml
make manifests  kubectl apply HelmChart CRDs (CCM, kured) → helm-controller installs them
make destroy    tear down all infrastructure (prompts for confirmation)
make help       show all targets
```

After `make kubeconfig`:
```bash
export KUBECONFIG=$(pwd)/kubeconfig.yaml
kubectl get nodes
```

### Cluster applications

CCM and kured are deployed via RKE2's built-in helm-controller using `HelmChart` CRDs. Terraform generates the manifests into `ansible/manifests/` and `make manifests` applies them with `kubectl`. The helm-controller picks them up and installs the charts automatically.

Deployment is gated by flags in `cluster.yaml`:

| Release | Flag | Description |
|---|---|---|
| `proxmox-cloud-controller-manager` | `ccm.enabled: true` | Node topology sync from Proxmox |
| `kured` | `kured.enabled: true` | Safe automatic node reboots |

The CCM manifest (including the API token) is generated from Terraform state and written to `ansible/manifests/ccm.yaml` (git-ignored, mode 600).

---

## Configuration

### `cluster.yaml`

Copy `cluster.yaml.example` and edit. Key sections:

| Section | Purpose |
|---|---|
| `cluster` | Cluster name and region label |
| `proxmox` | Proxmox API endpoint and TLS settings |
| `kubernetes` | RKE2 version, CNI, CIDRs, VIP, TLS SANs, extra args |
| `ubuntu` | Cloud image URL, SSH keys, NTP servers |
| `sizes` | Named VM size presets (`small`, `medium`, `large`) |
| `nodes` | Per-VM definitions: role, size, Proxmox placement, interfaces |
| `ccm` | Proxmox CCM enabled flag and chart version |
| `kured` | kured enabled flag and chart version |
| `ipam` | IP address pools (static dual-stack or DHCP) |

### `tofu/secrets.auto.tfvars`

Copy `tofu/secrets.auto.tfvars.example`:

```hcl
proxmox_endpoint     = "https://pve.example.com:8006"
proxmox_api_token    = "terraform@pve!terraform=<secret>"
proxmox_insecure     = true
proxmox_ssh_username = "root"

ansible_ssh_private_key_file = "~/.ssh/id_ed25519"
```

---

## Project layout

```
.
├── cluster.yaml              # Cluster config (git-ignored)
├── cluster.yaml.example      # Template — copy and edit
├── Makefile                  # Full deploy lifecycle
├── scripts/
│   ├── apply.sh              # tofu init + plan + apply + inventory + manifests extract
│   ├── inventory.sh          # Re-extract Ansible inventory and HelmChart manifests
│   ├── bootstrap.sh          # Run lablabs.rke2 Ansible role + place HelmChart manifests
│   ├── kubeconfig.sh         # Fetch kubeconfig from first CP node
│   └── destroy.sh            # tofu destroy with confirmation prompt
├── ansible/
│   ├── rke2.yml              # Main playbook (lablabs.rke2 role)
│   ├── manifests/            # Generated HelmChart manifests — kubectl apply (git-ignored)
│   └── inventory/            # Generated by scripts/inventory.sh (git-ignored)
└── tofu/
    ├── locals.tf              # cluster.yaml parsing + derived values
    ├── ipam.tf                # IP address allocation (local/DHCP)
    ├── images.tf              # Ubuntu cloud image per Proxmox node
    ├── cloudinit.tf           # Per-node cloud-init (netplan, SSH, packages)
    ├── vms.tf                 # Proxmox VM resources
    ├── rbac.tf                # CCM Proxmox user + token
    ├── rke2.tf                # RKE2 cluster token
    ├── validations.tf         # Plan-time config checks
    ├── outputs.tf             # Ansible inventory + HelmChart manifest outputs
    ├── secrets.auto.tfvars.example
    └── templates/
        ├── hosts.yaml.tpl
        ├── rke2_vars.yml.tpl
        ├── kured-helmchart.yaml.tpl
        └── ccm-helmchart.yaml.tpl
```

---

## IPAM

IP pools are declared under `ipam.pools` in `cluster.yaml`. Two providers:

- **local** — sequential dual-stack allocation. `v4_range`/`v6_range` format: `start_offset:count` (e.g. `"101:5"` → offsets 101–105).
- **dhcp** — interface uses DHCP/RA; no static config needed.

Allocation is sorted by `(vm_id, interface_index)` for stable, deterministic assignment across applies.

---

## Dual-stack networking

Stack priority is controlled by ordering in `cluster.yaml`:

- `kubernetes.pod_cidr` / `kubernetes.service_cidr` — first entry is the primary stack
- Per-node `rke2_node_ip` follows the IPAM address list order automatically

---

## Node naming

VM names are generated deterministically:

```
<cluster>-<role_abbrev>-<size>[-<feature>...]-<index:02d>
```

Examples: `mycluster-cp-small-01`, `mycluster-worker-large-01`

Index is assigned by ascending `vm_id` within the same role+size+feature group.

---

## Updating the Ubuntu image

Change `ubuntu.image_url` in `cluster.yaml` and run `make apply`. The image re-downloads to each Proxmox node. Existing VM disks have `ignore_changes` — only new VMs pick up the new image.

---

## Rotating the RKE2 token

```bash
cd tofu && tofu taint random_password.rke2_token && tofu apply
make inventory
make bootstrap
```

All nodes must be updated simultaneously — mismatched tokens prevent agents from joining.
