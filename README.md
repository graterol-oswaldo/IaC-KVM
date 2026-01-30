# Rocky Linux VM with Terraform

## Important Notes

**Current Setup:** This configuration uses the Rocky Linux 8.10 minimal ISO, which requires **manual installation** through the console. Cloud-init will only work AFTER you complete the OS installation.

### For Fully Automated Setup (Recommended)

Download a Rocky Linux cloud image instead:

```bash
cd isos/
wget https://download.rockylinux.org/pub/rocky/8/images/x86_64/Rocky-8-GenericCloud-Base.latest.x86_64.qcow2
cd ..
```

Then update `main.tf` to use the cloud image instead of the ISO:

```hcl
# Replace the ISO and main disk resources with:
resource "libvirt_volume" "rockylinux_base" {
  name   = "Rocky-8-GenericCloud-Base.latest.x86_64.qcow2"
  pool   = libvirt_pool.rockylinux_pool.name
  source = "./isos/Rocky-8-GenericCloud-Base.latest.x86_64.qcow2"
  format = "qcow2"
}

resource "libvirt_volume" "rockylinux_main_disk" {
  name           = "rockylinux-8-vm-disk.qcow2"
  base_volume_id = libvirt_volume.rockylinux_base.id
  pool           = libvirt_pool.rockylinux_pool.name
  size           = 21474836480 # 20GB
  format         = "qcow2"
}

# Remove the ISO disk from the VM configuration
```

## Usage with Current ISO Setup

### 1. Initialize Terraform
```bash
terraform init
```

### 2. Plan and Apply
```bash
terraform plan
terraform apply
```

### 3. Manual Installation Required
Since you're using the minimal ISO, you need to:

1. Connect to the VM console:
```bash
virsh console rockylinux-8-server
# Or use virt-manager GUI
virt-manager
```

2. Complete the Rocky Linux installation through the console
3. After installation, the cloud-init will configure SSH access on first boot

### 4. Connect via SSH
After installation and first boot:
```bash
# Get the IP address
terraform output vm_ip

# SSH into the VM
ssh rocky@<VM_IP>
# Or use the command from output
terraform output ssh_command
```

## SSH Configuration

- **User:** rocky
- **Authentication:** SSH key only (password disabled)
- **Public Key:** `/home/ograterol/.ssh/id_ed25519_github_ograterol-vlg.pub`
- **Sudo:** Passwordless sudo enabled

## VM Specifications

- **OS:** Rocky Linux 8.10
- **Memory:** 2048 MB
- **vCPU:** 2
- **Disk:** 20 GB
- **Network:** NAT (default libvirt network)

## Cleanup

```bash
terraform destroy
```

## Troubleshooting

### VM not getting IP address
```bash
virsh net-list
virsh net-start default
virsh net-autostart default
```

### Check VM status
```bash
virsh list --all
virsh dominfo rockylinux-8-server
```

### View VM console
```bash
virsh console rockylinux-8-server
# Press Ctrl+] to exit
```
