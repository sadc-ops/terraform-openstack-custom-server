output "id" {
  description = "ID of the vm"
  value       = openstack_compute_instance_v2.vm.id
}

output "console_user" {
  description = "Name of the console account, or null when there is none"
  value       = local.console_enabled ? local.console_user : null
}

output "ip" {
  description = "IPv4 address of the vm on its network port"
  value       = openstack_compute_instance_v2.vm.access_ip_v4
}
