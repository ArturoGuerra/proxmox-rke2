# RKE2 cluster token — generated once, stored in Terraform state.
# Shared between all server and agent nodes. Treat as sensitive.
#
# To view:   terraform output -raw rke2_token
# To rotate: terraform taint random_password.rke2_token && terraform apply
resource "random_password" "rke2_token" {
  length  = 64
  special = false
}

output "rke2_token" {
  description = "RKE2 cluster join token — used by all nodes. Sensitive."
  value       = random_password.rke2_token.result
  sensitive   = true
}
