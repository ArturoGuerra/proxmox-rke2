output "hosts_yaml" {
  description = "lablabs.rke2 Ansible inventory — extract with: terraform output -raw hosts_yaml"
  value = templatefile("${path.module}/templates/hosts.yaml.tpl", {
    node_map           = local.node_map
    controlplane_nodes = local.controlplane_nodes
    worker_nodes       = local.worker_nodes
    rke2_node_ips      = local.rke2_node_ips
    cluster_region     = local.cluster.region
    node_label         = try(local.k8s.node_label, [])
    node_taint         = try(local.k8s.node_taint, [])
    server_node_taint  = try(local.k8s.server_node_taint, [])
    agent_node_taint   = try(local.k8s.agent_node_taint, [])
    cni                = try(local.k8s.cni, "canal")
    flannel_backend    = try(local.k8s.flannel_backend, "vxlan")
    server_options     = try(local.k8s.server_options, [])
    agent_options      = try(local.k8s.agent_options, [])
  })
  sensitive = false
}

output "rke2_vars" {
  description = "lablabs.rke2 group_vars (group_vars/all/rke2.yml) — extract with: terraform output -raw rke2_vars"
  sensitive   = true
  value = templatefile("${path.module}/templates/rke2_vars.yml.tpl", {
    rke2_version            = local.k8s.version
    rke2_token              = random_password.rke2_token.result
    ansible_ssh_private_key = var.ansible_ssh_private_key_file
    kubevip_enabled         = local.rke2_kubevip_enabled
    api_vip                 = local.rke2_kubevip_enabled ? local.k8s.api_vip : ""
    kube_vip_iface          = local.rke2_kube_vip_iface
    cni                     = local.k8s.cni
    pod_cidr                = local.k8s.pod_cidr
    service_cidr            = local.k8s.service_cidr
    cluster_domain          = local.k8s.cluster_domain
    write_kubeconfig_mode   = local.k8s.write_kubeconfig_mode
    additional_sans         = try(local.k8s.tls_san, [])
    disable                 = try(local.k8s.disable, [])
    etcd_expose_metrics          = local.k8s.etcd_expose_metrics
    etcd_snapshot_schedule_cron  = try(local.k8s.etcd_snapshot_schedule_cron, "0 */12 * * *")
    etcd_snapshot_retention      = try(local.k8s.etcd_snapshot_retention, 5)
    etcd_snapshot_dir            = try(local.k8s.etcd_snapshot_dir, "")
    etcd_s3                      = try(local.k8s.etcd_s3, false)
    etcd_s3_endpoint             = try(local.k8s.etcd_s3_endpoint, "")
    etcd_s3_access_key           = try(local.k8s.etcd_s3_access_key, "")
    etcd_s3_secret_key           = try(local.k8s.etcd_s3_secret_key, "")
    etcd_s3_bucket               = try(local.k8s.etcd_s3_bucket, "")
    etcd_s3_region               = try(local.k8s.etcd_s3_region, "")
    etcd_s3_folder               = try(local.k8s.etcd_s3_folder, "")
    etcd_s3_skip_ssl_verify      = try(local.k8s.etcd_s3_skip_ssl_verify, false)
    kube_apiserver_args          = try(local.k8s.kube_apiserver_args, [])
    kubelet_args                 = try(local.k8s.kubelet_args, [])
    kube_proxy_args              = try(local.k8s.kube_proxy_args, [])
    kube_controller_manager_args = try(local.k8s.kube_controller_manager_args, [])
    kube_scheduler_args          = try(local.k8s.kube_scheduler_args, [])
    node_label                  = try(local.k8s.node_label, [])
    node_taint                  = try(local.k8s.node_taint, [])
    server_node_taint           = try(local.k8s.server_node_taint, [])
    agent_node_taint            = try(local.k8s.agent_node_taint, [])
  })
}

output "kured_manifest" {
  description = "kured HelmChart CRD — deploy to /var/lib/rancher/rke2/server/manifests/ on the first CP node"
  sensitive   = false
  value = try(local.cfg.kured.enabled, false) ? templatefile("${path.module}/templates/kured-helmchart.yaml.tpl", {
    kured_version = try(local.cfg.kured.chart_version, "5.5.1")
  }) : ""
}

output "nodelocaldns_manifest" {
  description = "HelmChartConfig enabling NodeLocal DNSCache in RKE2's bundled rke2-coredns chart"
  sensitive   = false
  value       = try(local.cfg.nodelocaldns.enabled, false) ? templatefile("${path.module}/templates/nodelocaldns.yaml.tpl", {}) : ""
}

output "node_problem_detector_manifest" {
  description = "node-problem-detector HelmChart CRD"
  sensitive   = false
  value = try(local.cfg.node_problem_detector.enabled, false) ? templatefile("${path.module}/templates/node-problem-detector-helmchart.yaml.tpl", {
    chart_version = try(local.cfg.node_problem_detector.chart_version, "2.3.13")
  }) : ""
}


output "node_ips" {
  description = "Map of node name → { ipv4, ipv6 } addresses across all interfaces"
  value = {
    for name, node in local.node_map : name => {
      ipv4 = [for addr in flatten([for iface in node.interfaces : iface.addresses]) : split("/", addr)[0] if !strcontains(addr, ":")]
      ipv6 = [for addr in flatten([for iface in node.interfaces : iface.addresses]) : split("/", addr)[0] if strcontains(addr, ":")]
    }
  }
  sensitive = false
}

