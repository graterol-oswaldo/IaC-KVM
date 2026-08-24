variable "vm_name" {
  description = "Name of the virtual machine and libvirt domain"
  type        = string
}

variable "vm_hostname" {
  description = "Hostname set inside the guest via cloud-init"
  type        = string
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

variable "pool_name" {
  description = "Name of the existing libvirt storage pool to use"
  type        = string
}

variable "base_volume_id" {
  description = "ID of the backing qcow2 base volume"
  type        = string
}

variable "network_id" {
  description = "ID of the libvirt network to attach the VM to"
  type        = string
}

variable "ssh_authorized_key" {
  description = "SSH public key injected into the guest via cloud-init"
  type        = string
  sensitive   = true
}

variable "cloud_init_template" {
  description = "Path to the cloud-init user-data template file"
  type        = string
}

variable "cloud_init_meta_template" {
  description = "Path to the cloud-init meta-data template file"
  type        = string
}

variable "additional_disks" {
  description = "List of additional writable data disks to attach to the VM"
  type = list(object({
    name = string
    size = number # Size in bytes
  }))
  default = []
}
