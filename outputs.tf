output "id" {
  description = "ID of the vm"
  value       = openstack_compute_instance_v2.vm.id
}

output "console_user" {
  description = "Name of the console account, or null when there is none"
  value       = var.console_account ? local.console_user : null
}

output "console_password" {
  description = "Password of the console account, or null when there is none"
  value       = one(random_password.console[*].result)
  sensitive   = true
}

output "ip" {
  description = "IPv4 address of the vm on its network port"
  value       = openstack_compute_instance_v2.vm.access_ip_v4
}
