variable "cluster_config_file" {
  description = "Path to cluster.yaml (default: repo root, resolved in locals.tf)"
  type        = string
  default     = null
}

variable "proxmox_endpoint" {
  description = "Proxmox VE API endpoint (e.g. https://pve.example.com:8006)"
  type        = string
}

variable "proxmox_api_token" {
  description = "Proxmox API token (format: user@realm!tokenid=secret)"
  type        = string
  sensitive   = true
}

variable "proxmox_insecure" {
  description = "Skip TLS certificate verification"
  type        = bool
  default     = false
}

variable "proxmox_ssh_username" {
  description = "SSH username for Proxmox node (used for snippet uploads)"
  type        = string
  default     = "root"
}

variable "ansible_ssh_private_key_file" {
  description = "Path to SSH private key for Ansible to reach cluster nodes"
  type        = string
  default     = "~/.ssh/id_ed25519"
}

