# KVM Lab — Linux VMs on KVM with Terraform

Terraform project that provisions one or more Linux cloud VMs on a local KVM/libvirt hypervisor, each with an optional set of extra data disks. Cloud-init handles first-boot configuration automatically. The defaults use Rocky Linux 8 but any cloud qcow2 image works.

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

# 4. Connect (vm_ip/ssh_command are the primary/first node; see vm_ips/ssh_commands for all nodes)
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
| `vms` | `[{ name = "lab-vm-01" }]` | List of VM specs — see below |
| `pool_path` | `/var/lib/libvirt/kvm-lab/pools` | Host path for storage pool |
| `base_image_path` | `./images/Rocky-8-GenericCloud...` | Path to cloud qcow2 |
| `libvirt_uri` | `qemu:///system` | libvirt URI |
| `network_name` | `kvm-lab` | Dedicated NAT network name |
| `network_cidr` | `192.168.200.0/24` | Network address range |
| `ssh_authorized_key` | **(required)** | SSH public key for the default user |

### `vms` — single-VM, multi-VM, and multi-disk are all the same input

Every VM in the lab, from one node with one disk up to a full multi-node lab with per-node extra disks, is described by a single `vms` list. Each entry:

| Field | Default | Description |
|---|---|---|
| `name` | **(required)** | libvirt domain name |
| `hostname` | `name` | Hostname inside guest |
| `memory` | `2048` | RAM in MB |
| `vcpu` | `2` | vCPU count |
| `disk_bytes` | `21474836480` | Main OS disk size (20 GiB) |
| `additional_disks` | `[]` | List of `{ name, size }` extra writable disks |

```hcl
# Single VM, single disk (the default)
vms = [
  { name = "lab-vm-01" }
]

# Single VM, multiple disks
vms = [
  {
    name = "lab-vm-01"
    additional_disks = [
      { name = "data1", size = 10737418240 }, # 10 GiB
      { name = "data2", size = 53687091200 }, # 50 GiB
    ]
  }
]

# Multi-VM lab, each node with its own overrides and disks
vms = [
  { name = "lab-vm-01" },
  {
    name              = "lab-vm-02"
    memory            = 4096
    vcpu              = 4
    additional_disks  = [{ name = "data1", size = 10737418240 }]
  },
]
```

Internally, `main.tf` fans this list out via `for_each` into one `modules/kvm-vm` instance per node — the same module handles both single- and multi-VM labs, so there's no separate code path to keep in sync. Extra disks attach as additional virtio devices (`/dev/vdb`, `/dev/vdc`, …); cloud-init does not currently partition/format/mount them automatically, so that still needs to be done inside the guest after boot.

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
