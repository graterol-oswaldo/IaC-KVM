locals {
  primary_vm_name = sort(keys(module.lab_nodes))[0]
}

output "vm_name" {
  description = "Primary VM name (first node, alphabetically) for single-node compatibility helpers"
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
  description = "Names of all provisioned VMs"
  value       = keys(module.lab_nodes)
}

output "vm_ips" {
  description = "Map of VM name to IP address"
  value = {
    for name, node in module.lab_nodes :
    name => node.vm_ip
  }
}

output "ssh_commands" {
  description = "Map of VM name to SSH command"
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
