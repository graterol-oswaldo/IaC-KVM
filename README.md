# KVM Lab — Linux VMs on KVM with Terraform

Terraform project that provisions Linux cloud VMs on a local KVM/libvirt hypervisor. Cloud-init handles first-boot configuration automatically. The defaults use Rocky Linux 8 but any cloud qcow2 image works.

## Prerequisites

- KVM/libvirt installed and running (`systemctl status libvirtd`)
- Terraform >= 1.0
- A Linux cloud image (qcow2) placed in `images/`. Example using Rocky Linux 8:

```bash
cd images/
wget https://download.rockylinux.org/pub/rocky/8/images/x86_64/Rocky-8-GenericCloud-Base.latest.x86_64.qcow2
cd ..
```

## Quick start

```bash
# 1. Copy the example vars file and fill in your values
cp terraform.tfvars.example terraform.tfvars
$EDITOR terraform.tfvars

# 2. Initialise providers
make init   # or: terraform init

# 3. Preview and apply
make plan   # or: terraform plan
make apply  # or: terraform apply  (also tightens state file permissions)

# 4. Connect to the primary VM
make ssh    # or: ssh rocky@$(terraform output -raw vm_ip)

# List every VM IP or SSH command
terraform output vm_ips
terraform output ssh_commands
```

## Variables

All tunable values live in [variables.tf](variables.tf). The only **required** variable (no default) is `ssh_authorized_key`.

Supply it via:

```bash
# Option A — environment variable (recommended, never touches disk)
export TF_VAR_ssh_authorized_key="$(cat ~/.ssh/id_ed25519.pub)"
terraform apply

# Option B — terraform.tfvars (already in .gitignore)
echo 'ssh_authorized_key = "ssh-ed25519 AAAA..."' >> terraform.tfvars
```

| Variable | Default | Description |
|---|---|---|
| `vm_names` | `lab-vm-01`, `lab-vm-02` | VM names to create; hostnames match the names |
| `vm_memory` | `2048` | RAM in MB |
| `vm_vcpu` | `2` | vCPU count |
| `vm_disk_bytes` | `21474836480` | Disk size (20 GiB) |
| `pool_path` | `/var/lib/libvirt/kvm-lab/pools` | Host path for storage pool |
| `base_image_path` | `./images/Rocky-8-GenericCloud...` | Path to cloud qcow2 |
| `libvirt_uri` | `qemu:///system` | libvirt URI |
| `network_name` | `kvm-lab` | Dedicated NAT network name |
| `network_cidr` | `192.168.200.0/24` | Network address range |
| `ssh_authorized_key` | **(required)** | SSH public key for the default user |

## Multi-VM usage

The root module now creates one `modules/kvm-vm/` instance per entry in `var.vm_names`:

```hcl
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
```

The compatibility outputs `vm_name`, `vm_ip`, and `ssh_command` still point to the first VM in sorted order, while `vm_names`, `vm_ips`, and `ssh_commands` expose the full multi-VM set.

## Security notes

- SSH password auth is disabled; key-only access enforced via cloud-init.
- Root login is disabled (`disable_root: true`).
- The default user requires a password for sudo (principle of least privilege).
- SSH keys are passed as Terraform variables — never committed to the repository.
- State files are mode `0600` after every `make apply`.
- Pre-commit hooks (`make scan` or `pre-commit run --all-files`) run gitleaks and tfsec.
- VNC is not password-protected at the provider level; firewall ports 5900–5999 on the KVM host.

## VM Specifications (defaults)

| Property | Value |
|---|---|
| OS | Rocky Linux 8 (GenericCloud) |
| Memory | 2048 MB |
| vCPU | 2 |
| Disk | 20 GiB (qcow2 CoW) |
| Network | Dedicated NAT `192.168.200.0/24` |

## Makefile targets

| Target | Description |
|---|---|
| `make init` | `terraform init` |
| `make plan` | `terraform plan` |
| `make apply` | `terraform apply` + secure state files |
| `make destroy` | `terraform destroy` |
| `make ssh` | SSH into the VM |
| `make console` | `virsh console` serial access |
| `make state-secure` | `chmod 600` on state files |
| `make scan` | Run tfsec + gitleaks |

## Cleanup

```bash
make destroy
```

## Troubleshooting

```bash
# VM not getting an IP
virsh net-list
virsh net-start kvm-lab
virsh net-autostart kvm-lab

# Check VM status
virsh list --all
virsh dominfo lab-vm-01

# Serial console (Ctrl+] to exit)
make console
```
