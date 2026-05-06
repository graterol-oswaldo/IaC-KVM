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

module "lab_nodes" {
  for_each = toset(var.vm_names)
  source   = "./modules/kvm-vm"

  vm_name                  = each.key
  vm_hostname              = each.key
  vm_memory                = var.vm_memory
  vm_vcpu                  = var.vm_vcpu
  vm_disk_bytes            = var.vm_disk_bytes
  pool_name                = libvirt_pool.lab_pool.name
  base_volume_id           = libvirt_volume.base_image.id
  network_id               = libvirt_network.lab_net.id
  ssh_authorized_key       = var.ssh_authorized_key
  cloud_init_template      = "${path.module}/cloud-init.yml.tpl"
  cloud_init_meta_template = "${path.module}/cloud-init-meta.yml"
}
