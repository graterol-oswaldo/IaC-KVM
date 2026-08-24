variable "vms" {
  description = "List of VMs to provision. One entry deploys a single-VM lab; multiple entries fan out to a multi-VM lab. Each entry may declare its own additional_disks."
  type = list(object({
    name       = string
    hostname   = optional(string)
    memory     = optional(number, 2048)
    vcpu       = optional(number, 2)
    disk_bytes = optional(number, 21474836480) # 20 GiB
    additional_disks = optional(list(object({
      name = string
      size = number # Size in bytes
    })), [])
  }))
  default = [
    {
      name = "lab-vm-01"
    }
  ]
}

variable "pool_path" {
  description = "Absolute path on the hypervisor host for the libvirt storage pool"
  type        = string
  default     = "/var/lib/libvirt/kvm-lab/pools"
}

variable "base_image_path" {
  description = "Path to the cloud qcow2 image used as the backing disk"
  type        = string
  default     = "./images/Rocky-8-GenericCloud-Base.latest.x86_64.qcow2"
}

variable "libvirt_uri" {
  description = "libvirt connection URI (use qemu+ssh://user@host/system for remote)"
  type        = string
  default     = "qemu:///system"
}

variable "network_name" {
  description = "Name of the libvirt virtual network to create for this lab"
  type        = string
  default     = "kvm-lab"
}

variable "network_cidr" {
  description = "IPv4 CIDR for the dedicated lab virtual network"
  type        = string
  default     = "192.168.200.0/24"
}

variable "ssh_authorized_key" {
  description = "SSH public key injected into the guest via cloud-init. Supply via TF_VAR_ssh_authorized_key or terraform.tfvars."
  type        = string
  sensitive   = true
}

# Note: the dmacvicar/libvirt provider does not support VNC passwords via Terraform.
# Secure VNC by firewalling the KVM host's VNC port range (5900–5999) at the OS level.
