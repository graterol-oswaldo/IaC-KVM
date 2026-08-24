terraform {
  required_providers {
    libvirt = {
      source  = "dmacvicar/libvirt"
      version = "~> 0.8.0"
    }
  }
}

provider "libvirt" {
  uri = var.libvirt_uri
}

# Dedicated virtual network for this lab (avoids sharing the libvirt "default" NAT)
resource "libvirt_network" "lab_net" {
  name      = var.network_name
  mode      = "nat"
  domain    = "${var.network_name}.local"
  addresses = [var.network_cidr]
  autostart = true

  dhcp {
    enabled = true
  }

  dns {
    enabled = true
  }
}

# Storage pool where all disk images live
resource "libvirt_pool" "lab_pool" {
  name = "lab-pool"
  type = "dir"

  target {
    path = var.pool_path
  }
}

# Read-only backing image (copy-on-write base)
resource "libvirt_volume" "base_image" {
  name   = basename(var.base_image_path)
  pool   = libvirt_pool.lab_pool.name
  source = var.base_image_path
  format = "qcow2"
}

# One or more VM nodes for this lab (single-VM and multi-VM are the same code path)
module "lab_nodes" {
  for_each = { for vm in var.vms : vm.name => vm }
  source   = "./modules/kvm-vm"

  vm_name                  = each.value.name
  vm_hostname              = coalesce(each.value.hostname, each.value.name)
  vm_memory                = each.value.memory
  vm_vcpu                  = each.value.vcpu
  vm_disk_bytes            = each.value.disk_bytes
  additional_disks         = each.value.additional_disks
  pool_name                = libvirt_pool.lab_pool.name
  base_volume_id           = libvirt_volume.base_image.id
  network_id               = libvirt_network.lab_net.id
  ssh_authorized_key       = var.ssh_authorized_key
  cloud_init_template      = "${path.module}/cloud-init.yml.tpl"
  cloud_init_meta_template = "${path.module}/cloud-init-meta.yml"
}
