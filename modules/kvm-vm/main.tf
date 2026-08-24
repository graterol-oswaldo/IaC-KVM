terraform {
  required_providers {
    libvirt = {
      source = "dmacvicar/libvirt"
    }
  }
}

resource "libvirt_volume" "main_disk" {
  name           = "${var.vm_name}-disk.qcow2"
  base_volume_id = var.base_volume_id
  pool           = var.pool_name
  size           = var.vm_disk_bytes
  format         = "qcow2"
}

resource "libvirt_volume" "additional_disks" {
  for_each = { for disk in var.additional_disks : disk.name => disk }

  name   = "${var.vm_name}-${each.value.name}.qcow2"
  pool   = var.pool_name
  size   = each.value.size
  format = "qcow2"
}

resource "libvirt_cloudinit_disk" "init" {
  name = "${var.vm_name}-cloudinit.iso"
  pool = var.pool_name

  user_data = templatefile(var.cloud_init_template, {
    ssh_key = var.ssh_authorized_key
  })

  meta_data = templatefile(var.cloud_init_meta_template, {
    hostname = var.vm_hostname
  })
}

resource "libvirt_domain" "vm" {
  name   = var.vm_name
  memory = var.vm_memory
  vcpu   = var.vm_vcpu

  network_interface {
    network_id     = var.network_id
    wait_for_lease = true
  }

  cloudinit = libvirt_cloudinit_disk.init.id

  disk {
    volume_id = libvirt_volume.main_disk.id
    scsi      = true
  }

  dynamic "disk" {
    for_each = libvirt_volume.additional_disks
    content {
      volume_id = disk.value.id
      scsi      = true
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

  graphics {
    type        = "vnc"
    listen_type = "address"
    autoport    = true
  }
}
