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

# Writable OS disk, thin-provisioned from the backing image
resource "libvirt_volume" "main_disk" {
  name           = "${var.vm_name}-disk.qcow2"
  base_volume_id = libvirt_volume.base_image.id
  pool           = libvirt_pool.lab_pool.name
  size           = var.vm_disk_bytes
  format         = "qcow2"
}

# Writable additional data disks
resource "libvirt_volume" "additional_disks" {
  for_each = { for idx, disk in var.additional_disks : idx => disk }

  name    = "${var.vm_name}-${each.value.name}.qcow2"
  pool    = libvirt_pool.lab_pool.name
  size    = each.value.size
  format  = "qcow2" 
}


# Cloud-init ISO (SSH key injected at plan time, never stored in tracked files)
resource "libvirt_cloudinit_disk" "init" {
  name = "${var.vm_name}-cloudinit.iso"
  pool = libvirt_pool.lab_pool.name

  user_data = templatefile("${path.module}/cloud-init.yml.tpl", {
    ssh_key = var.ssh_authorized_key
  })

  meta_data = templatefile("${path.module}/cloud-init-meta.yml", {
    hostname = var.vm_hostname
  })
}

# Virtual machine domain
resource "libvirt_domain" "lab_vm" {
  name   = var.vm_name
  memory = var.vm_memory
  vcpu   = var.vm_vcpu

  network_interface {
    network_id     = libvirt_network.lab_net.id
    wait_for_lease = true
  }

  cloudinit = libvirt_cloudinit_disk.init.id

  disk {
    volume_id = libvirt_volume.main_disk.id
  }

  # Additional data disks
  dynamic "disk" {
    for_each = libvirt_volume.additional_disks
    content {
      volume_id = disk.value.id
    }
  }

  boot_device {
    dev = ["hd"]
  }

  console {
    type        = "pty"
    target_port = "0"
    target_type = "serial"
  }

  # VNC password is not supported by the dmacvicar/libvirt provider.
  # Protect VNC by firewalling the host port (5900+) or removing this block
  # and using `virsh console` exclusively.
  graphics {
    type        = "vnc"
    listen_type = "address"
    autoport    = true
  }
}
