output "vm_name" {
  value = libvirt_domain.lab_vm.name
}

output "vm_ip" {
  value = try(libvirt_domain.lab_vm.network_interface[0].addresses[0], "IP not available yet")
}

output "ssh_command" {
  value = "ssh rocky@${try(libvirt_domain.lab_vm.network_interface[0].addresses[0], "PENDING")}"
}

output "network_id" {
  description = "ID of the dedicated lab virtual network"
  value       = libvirt_network.lab_net.id
}

output "network_cidr" {
  description = "CIDR of the dedicated lab virtual network"
  value       = var.network_cidr
}