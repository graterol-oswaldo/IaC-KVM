output "vm_name" {
  value = libvirt_domain.vm.name
}

output "vm_ip" {
  value = try(libvirt_domain.vm.network_interface[0].addresses[0], "IP not available yet")
}

output "ssh_command" {
  value = "ssh rocky@${try(libvirt_domain.vm.network_interface[0].addresses[0], "PENDING")}"
}
