variable "vm_name" {
  description = "Name of the virtual machine and libvirt domain"
  type        = string
  default     = "lab-vm-01"
}

variable "vm_hostname" {
  description = "Hostname set inside the guest via cloud-init"
  type        = string
  default     = "lab-vm-01"
}

variable "vm_memory" {
  description = "RAM allocated to the VM in MB"
  type        = number
  default     = 2048
}

variable "vm_vcpu" {
  description = "Number of virtual CPUs"
  type        = number
  default     = 2
}

variable "vm_disk_bytes" {
  description = "Main OS disk size in bytes (default 20 GiB)"
  type        = number
  default     = 21474836480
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

variable "additional_disks" {
  description = "List od additional data disks to attach to the VM"
  type = list(object({
    name = string
    size = number    # Size in bytes
  }))
  default = []
}

# Note: the dmacvicar/libvirt provider does not support VNC passwords via Terraform.
# Secure VNC by firewalling the KVM host's VNC port range (5900–5999) at the OS level.
