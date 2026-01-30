terraform {
  required_providers {
    libvirt = {
      source  = "dmacvicar/libvirt"
      version = "~> 0.8.0"
    }
  }
}

provider "libvirt" {
  uri = "qemu:///system" # Change to qemu+ssh://user@host/system for remote
}

# 1. Storage Pool (where disks will live)
resource "libvirt_pool" "rockylinux_pool" {
  name = "rockylinux-pool"
  type = "dir"
  
  target {
    path = "/var/lib/libvirt/kvm-lab/pools"
  }
}

# 2. The rockylinux ISO (The Installation Media)
resource "libvirt_volume" "rockylinux_iso" {
  name   = "Rocky-8.10-x86_64-minimal.iso"
  pool   = libvirt_pool.rockylinux_pool.name
  source = "./isos/Rocky-8.10-x86_64-minimal.iso" # Path to ISO on the KVM host
  format = "raw"
}

# 3. The Target Disk (20GB Volume where OS will be installed)
resource "libvirt_volume" "rockylinux_main_disk" {
  name   = "rockylinux-8-vm-disk.qcow2"
  pool   = libvirt_pool.rockylinux_pool.name
  size   = 21474836480 # 20GB in bytes
  format = "qcow2"
}

# 4. Cloud-Init ISO (for automated configuration)
resource "libvirt_cloudinit_disk" "commoninit" {
  name      = "rockylinux-cloudinit.iso"
  pool      = libvirt_pool.rockylinux_pool.name
  user_data = file("${path.module}/cloud-init.yml")
  meta_data = templatefile("${path.module}/cloud-init-meta.yml", {
    hostname = "rockylinux-8-server"
  })
}

# 5. The Virtual Machine (Domain)
resource "libvirt_domain" "rockylinux_vm" {
  name   = "rockylinux-8-server"
  memory = "2048"
  vcpu   = 2

  network_interface {
    network_name   = "default" # Use a bridge or NAT network existing in libvirt
    wait_for_lease = true
  }

  # Cloud-init configuration
  cloudinit = libvirt_cloudinit_disk.commoninit.id

  # The Main Disk
  disk {
    volume_id = libvirt_volume.rockylinux_main_disk.id
  }

  # The ISO Image as a CD-ROM
  disk {
    volume_id = libvirt_volume.rockylinux_iso.id
  }

  # Boot configuration: prioritize the CD-ROM for the first run
  boot_device {
    dev = ["hd", "cdrom"]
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