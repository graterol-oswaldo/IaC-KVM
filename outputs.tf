locals {
  primary_vm_name = sort(keys(module.lab_nodes))[0]
}

output "vm_name" {
  description = "Primary VM name for single-node compatibility helpers"
  value       = local.primary_vm_name
}

output "vm_ip" {
  description = "Primary VM IP for single-node compatibility helpers"
  value       = module.lab_nodes[local.primary_vm_name].vm_ip
}

output "ssh_command" {
  description = "Primary VM SSH command for single-node compatibility helpers"
  value       = module.lab_nodes[local.primary_vm_name].ssh_command
}

output "vm_names" {
  value = keys(module.lab_nodes)
}

output "vm_ips" {
  value = {
    for name, node in module.lab_nodes :
    name => node.vm_ip
  }
}

output "ssh_commands" {
  value = {
    for name, node in module.lab_nodes :
    name => node.ssh_command
  }
}

output "network_id" {
  description = "ID of the dedicated lab virtual network"
  value       = libvirt_network.lab_net.id
}

output "network_cidr" {
  description = "CIDR of the dedicated lab virtual network"
  value       = var.network_cidr
}