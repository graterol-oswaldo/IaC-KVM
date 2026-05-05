# Understanding This Project — A Terraform & IaC Learning Guide

This document explains every file and concept in this project from first principles. It is intended to be read as a learning reference: not just *what* each piece does, but *why* it exists and how it relates to broader IaC and Terraform concepts.

---

## Table of Contents

1. [What is IaC and why it matters](#1-what-is-iac-and-why-it-matters)
2. [What is Terraform](#2-what-is-terraform)
3. [What is KVM and libvirt](#3-what-is-kvm-and-libvirt)
4. [Project structure overview](#4-project-structure-overview)
5. [The Terraform execution model](#5-the-terraform-execution-model)
6. [File-by-file breakdown](#6-file-by-file-breakdown)
   - [main.tf — resources](#mainf--resources)
   - [variables.tf — inputs](#variablestf--inputs)
   - [outputs.tf — outputs](#outputstf--outputs)
   - [cloud-init.yml.tpl — guest configuration](#cloud-inityml-tpl--guest-configuration)
   - [cloud-init-meta.yml — instance identity](#cloud-init-metayml--instance-identity)
   - [Makefile — developer ergonomics](#makefile--developer-ergonomics)
   - [.pre-commit-config.yaml — automated guardrails](#pre-commit-configyaml--automated-guardrails)
   - [.gitignore — what never enters version control](#gitignore--what-never-enters-version-control)
   - [terraform.tfvars.example — safe secrets template](#terraformtfvarsexample--safe-secrets-template)
7. [The module system](#7-the-module-system)
   - [Why modules exist](#why-modules-exist)
   - [Root module vs child module](#root-module-vs-child-module)
   - [modules/kvm-vm/](#moduleskvm-vm)
8. [Resource dependency graph](#8-resource-dependency-graph)
9. [Storage: two directories, two roles](#9-storage-two-directories-two-roles)
10. [How cloud-init works](#10-how-cloud-init-works)
11. [Security model](#11-security-model)
12. [Scaling from one VM to many](#12-scaling-from-one-vm-to-many)
13. [Key Terraform concepts illustrated by this project](#13-key-terraform-concepts-illustrated-by-this-project)
14. [Suggested learning path](#14-suggested-learning-path)

---

## 1. What is IaC and why it matters

**Infrastructure as Code (IaC)** means describing your infrastructure — servers, networks, storage, firewalls — in text files that can be read, reviewed, version-controlled, and re-applied identically every time.

Without IaC, infrastructure is built by hand: someone clicks through a UI or runs ad-hoc commands. The result is a system that is:

- Hard to reproduce (the person who built it may not remember what they did)
- Hard to audit (no record of what changed, when, or why)
- Fragile (a new engineer builds a "similar" machine and it behaves differently)

With IaC, the infrastructure definition lives in git alongside the application code. Every change is a commit. Every environment — dev, staging, production — can be an identical copy created from the same files.

This project is a minimal, concrete IaC example: one configuration file set that reliably produces the same KVM virtual machine on any compatible Linux host.

---

## 2. What is Terraform

Terraform is an IaC tool made by HashiCorp. You write **configuration files** (`.tf`) that describe the desired state of your infrastructure. Terraform figures out what currently exists, compares it to what you declared, and makes only the changes needed to reach that state.

### Core concepts

| Concept | What it means |
|---|---|
| **Provider** | A plugin that knows how to talk to a specific API (AWS, GCP, libvirt, etc.) |
| **Resource** | A single piece of infrastructure you want Terraform to manage (a VM, a network, a disk) |
| **Variable** | A parameterised input so the same config can produce different results |
| **Output** | A value Terraform exposes after apply (an IP address, an ID) |
| **State** | A JSON file Terraform uses to track what it has already created |
| **Module** | A reusable group of resources with its own inputs and outputs |

### The Terraform workflow

```
terraform init    # download providers, set up .terraform/
terraform plan    # compare current state to desired state, show the diff
terraform apply   # execute the plan, update state
terraform destroy # tear down everything tracked in state
```

Nothing is created or destroyed until you explicitly run `apply`.

---

## 3. What is KVM and libvirt

**KVM (Kernel-based Virtual Machine)** is a Linux kernel module that turns the host machine into a hypervisor — a system that can run isolated virtual machines using hardware virtualisation (Intel VT-x / AMD-V).

**libvirt** is a management API and daemon (`libvirtd`) that sits on top of KVM (and other hypervisors). It provides a unified interface for managing VMs, virtual networks, and storage pools via XML definitions or client libraries.

**QEMU** is the emulator that libvirt uses to actually run VMs. In practice "KVM" and "QEMU/KVM" are used interchangeably.

The Terraform provider used here, `dmacvicar/libvirt`, translates Terraform resource declarations into libvirt API calls — so you never write XML by hand.

```
You write .tf files
  → Terraform calls dmacvicar/libvirt provider
    → Provider calls libvirt API (libvirtd)
      → libvirt calls QEMU/KVM
        → VM runs on hardware
```

---

## 4. Project structure overview

```
.
├── main.tf                    # All resource declarations (the "what to build")
├── variables.tf               # All input variables (the "what can be customised")
├── outputs.tf                 # Values exposed after apply (the "what to report")
├── cloud-init.yml.tpl         # Guest first-boot configuration template
├── cloud-init-meta.yml        # Guest instance identity (hostname)
├── Makefile                   # Convenience targets wrapping terraform/virsh commands
├── .pre-commit-config.yaml    # Git hooks: secret scanning + IaC linting
├── .gitignore                 # Files that must never enter version control
├── terraform.tfvars.example   # Template for your local (gitignored) variable values
├── images/                    # Source OS images (downloaded manually, gitignored)
├── pools/                     # Runtime disks managed by libvirt (gitignored)
├── disks/                     # Optional extra disks (gitignored)
└── modules/
    └── kvm-vm/                # Reusable module: one complete VM definition
        ├── main.tf
        ├── variables.tf
        └── outputs.tf
```

The three-file pattern (`main.tf` + `variables.tf` + `outputs.tf`) appears at every level — root and module. This is the Terraform convention for organising a configuration unit.

---

## 5. The Terraform execution model

Understanding what happens when you run `terraform apply` makes every file's purpose clear.

```
1. INIT     terraform reads main.tf, downloads the libvirt provider plugin
2. PLAN     terraform reads current state (terraform.tfstate) and calls the
            libvirt API to see what exists; it then diffs desired vs actual
3. APPLY    terraform executes the plan in dependency order:
              a. create libvirt_network.lab_net
              b. create libvirt_pool.lab_pool
              c. create libvirt_volume.base_image  (depends on pool)
              d. create libvirt_volume.main_disk   (depends on base_image)
              e. create libvirt_cloudinit_disk.init (depends on pool)
              f. create libvirt_domain.lab_vm       (depends on network, disk, cloudinit)
4. STATE    terraform writes a JSON record of everything it created to
            terraform.tfstate — this is how it knows what to update or destroy later
```

Terraform automatically resolves the order from the references in your code. You declare *what* you want; Terraform works out *in what order* to create it.

---

## 6. File-by-file breakdown

### `main.tf` — resources

This is the core of the configuration. Every `resource` block tells Terraform to manage one real thing.

```hcl
terraform {
  required_providers {
    libvirt = {
      source  = "dmacvicar/libvirt"
      version = "~> 0.8.0"
    }
  }
}
```

The `terraform {}` block locks the provider version. `~> 0.8.0` means "any 0.8.x release" — it accepts patch updates but not breaking minor or major bumps. This ensures every person who runs `terraform init` gets the same provider binary.

```hcl
provider "libvirt" {
  uri = var.libvirt_uri
}
```

The provider block configures *how* Terraform connects to libvirt. `qemu:///system` connects to the local host's libvirt daemon over a Unix socket. Changing this to `qemu+ssh://user@remote-host/system` lets you manage a remote KVM host without touching any other file.

#### The five resources in sequence

**1. `libvirt_network.lab_net` — virtual network**

```hcl
resource "libvirt_network" "lab_net" {
  name      = var.network_name
  mode      = "nat"
  domain    = "${var.network_name}.local"
  addresses = [var.network_cidr]
  autostart = true
  dhcp { enabled = true }
  dns  { enabled = true }
}
```

Creates an isolated NAT network dedicated to this lab. VMs inside it can reach the internet (via the host's NAT), but are not exposed to the LAN.

- `mode = "nat"` — guest traffic is masqueraded behind the host IP
- `domain` — sets the DNS search domain inside the network (e.g. `lab-vm-01.kvm-lab.local`)
- `autostart = true` — libvirt brings this network up on host boot
- `dhcp` — guests get IPs automatically from this network's DHCP server

Why not use libvirt's built-in `"default"` network? Because the default is shared by every project on the host, which creates invisible dependencies and subnet conflicts as soon as you run more than one lab.

**2. `libvirt_pool.lab_pool` — storage pool**

```hcl
resource "libvirt_pool" "lab_pool" {
  name = "lab-pool"
  type = "dir"
  target { path = var.pool_path }
}
```

A storage pool is a directory that libvirt manages as a container for disk images. Terraform creates the directory, registers it with libvirt, and all subsequent disk resources reference it by name. This decouples disk locations from disk definitions.

**3. `libvirt_volume.base_image` — backing image**

```hcl
resource "libvirt_volume" "base_image" {
  name   = basename(var.base_image_path)
  pool   = libvirt_pool.lab_pool.name
  source = var.base_image_path
  format = "qcow2"
}
```

This imports the cloud image from `images/` into the storage pool. The result is a read-only base volume. No VM writes directly to this disk — it is the backing store for copy-on-write.

`basename()` is a Terraform built-in function that extracts the filename from a path string (e.g. `"./images/Rocky-8.qcow2"` → `"Rocky-8.qcow2"`).

**4. `libvirt_volume.main_disk` — VM OS disk**

```hcl
resource "libvirt_volume" "main_disk" {
  name           = "${var.vm_name}-disk.qcow2"
  base_volume_id = libvirt_volume.base_image.id
  pool           = libvirt_pool.lab_pool.name
  size           = var.vm_disk_bytes
  format         = "qcow2"
}
```

This is the writable disk the VM actually runs on. It uses **qcow2 copy-on-write (CoW)**: instead of copying the entire base image (which may be several gigabytes), this volume starts empty and only stores the *differences* from the base. The VM reads unchanged blocks from the base image and writes new blocks to this volume.

Benefits:
- Fast provisioning (no full copy)
- Multiple VMs can share one base image
- Easy to reset a VM: destroy this volume and create a new one

`base_volume_id = libvirt_volume.base_image.id` is a **resource reference** — Terraform reads the `.id` attribute from the base_image resource and wires it in. This also creates an implicit dependency: Terraform knows it must create `base_image` before `main_disk`.

**5. `libvirt_cloudinit_disk.init` — cloud-init ISO**

```hcl
resource "libvirt_cloudinit_disk" "init" {
  name      = "${var.vm_name}-cloudinit.iso"
  pool      = libvirt_pool.lab_pool.name
  user_data = templatefile("${path.module}/cloud-init.yml.tpl", {
    ssh_key = var.ssh_authorized_key
  })
  meta_data = templatefile("${path.module}/cloud-init-meta.yml", {
    hostname = var.vm_hostname
  })
}
```

libvirt generates a small ISO image from two YAML documents. The VM's init system mounts this ISO on first boot and uses it to configure the guest. The SSH key is injected here at plan time via `templatefile()` — it is never stored in any tracked file.

`${path.module}` is a Terraform built-in that resolves to the directory containing the current `.tf` file, so the template paths work correctly regardless of where Terraform is invoked from.

**6. `libvirt_domain.lab_vm` — the virtual machine**

```hcl
resource "libvirt_domain" "lab_vm" {
  name   = var.vm_name
  memory = var.vm_memory
  vcpu   = var.vm_vcpu
  ...
}
```

A *domain* is libvirt's term for a virtual machine. This resource wires together the network, disk, and cloud-init ISO into a running VM. Key sub-blocks:

- `network_interface` — attaches the VM to the dedicated lab network; `wait_for_lease = true` tells Terraform to block until the VM gets a DHCP lease before continuing
- `cloudinit` — attaches the cloud-init ISO so first-boot configuration runs automatically
- `disk` — attaches the writable OS disk
- `boot_device` — `["hd"]` means boot from the hard disk only (cloud images do not need CD-ROM boot)
- `console` — creates a serial console accessible via `virsh console`
- `graphics` — enables VNC so you can connect a graphical viewer if needed

---

### `variables.tf` — inputs

Variables make a configuration reusable. Instead of hardcoding values in `main.tf`, you declare them here and Terraform prompts for or substitutes them at runtime.

```hcl
variable "ssh_authorized_key" {
  description = "..."
  type        = string
  sensitive   = true   # Terraform will not print this value in logs or plan output
}
```

Every variable has three optional attributes:
- `description` — shown in `terraform plan` output and documentation
- `type` — enforced by Terraform (`string`, `number`, `bool`, `list(...)`, `map(...)`, `object(...)`)
- `default` — if absent, the variable is *required* and must be supplied by the caller

Variables without defaults force the caller to make a deliberate choice. `ssh_authorized_key` has no default intentionally — there is no sensible universal value for it.

**How values are supplied (in order of precedence, highest first):**

1. `-var` flag on the command line: `terraform apply -var vm_name=test-01`
2. Environment variable: `export TF_VAR_vm_name=test-01`
3. `terraform.tfvars` or `*.auto.tfvars` file (gitignored)
4. The `default` value in `variables.tf`

---

### `outputs.tf` — outputs

After `terraform apply`, outputs display values and make them queryable:

```bash
terraform output vm_ip           # prints the IP
terraform output -raw vm_ip      # prints just the value, no formatting
terraform output ssh_command     # prints the ready-to-use SSH command
```

Outputs also allow one Terraform configuration to consume values from another. In this project the `network_id` output is what the `modules/kvm-vm/` module needs as an input — the root module passes it through.

The `try()` function is Terraform's graceful fallback: `try(expr, "fallback")` returns `"fallback"` if `expr` throws an error (e.g. if the IP has not been assigned yet).

---

### `cloud-init.yml.tpl` — guest configuration

Cloud-init is a standard Linux service that runs on first boot of cloud images. It reads a YAML document (called *user-data*) and applies configuration: creating users, writing files, running commands, installing packages.

This file is a **Terraform template** (`.tpl`), not a static YAML file. The `${ssh_key}` placeholder is substituted by Terraform before the file is passed to cloud-init:

```yaml
#cloud-config
users:
  - name: rocky
    sudo: ALL=(ALL:ALL) ALL       # sudo requires a password
    groups: users, admin, wheel
    shell: /bin/bash
    ssh_authorized_keys:
      - ${ssh_key}                # injected from var.ssh_authorized_key

ssh_pwauth: false                 # disable password login — key only
disable_root: true                # prevent direct root login

package_update: true
package_upgrade: true
packages:
  - qemu-guest-agent              # allows the hypervisor to query VM state
  - vim
  - curl
  - wget

timezone: Europe/Madrid

power_state:
  mode: reboot
  condition: true                 # reboot after updates if kernel changed
```

Key security decisions:
- `ssh_pwauth: false` — brute-force attacks on passwords become impossible
- `disable_root: true` — privilege escalation must go through the named user
- `sudo: ALL=(ALL:ALL) ALL` — sudo is allowed but requires the user's password

---

### `cloud-init-meta.yml` — instance identity

```yaml
instance-id: ${hostname}
local-hostname: ${hostname}
```

The *meta-data* document tells cloud-init the identity of this instance. `instance-id` is used by cloud-init to decide whether it has already run on this machine — if the ID changes, cloud-init re-runs. `local-hostname` sets the machine's hostname at boot.

These are kept in a separate file from user-data because they serve a different purpose and change independently (you might clone the user-data but always need a unique instance-id per VM).

---

### `Makefile` — developer ergonomics

The Makefile is not part of Terraform. It is a shell-level convenience layer that wraps common command sequences:

```makefile
apply:
    terraform apply
    $(MAKE) state-secure     # automatically tighten state file permissions after every apply
```

`$(MAKE) state-secure` calls the `state-secure` target recursively, ensuring state files are always `0600` after any apply — even if you forget to run it manually.

Makefiles reduce cognitive load: instead of remembering `ssh rocky@$(terraform output -raw vm_ip)`, you type `make ssh`.

---

### `.pre-commit-config.yaml` — automated guardrails

Pre-commit hooks are scripts that run automatically before every `git commit`. If a hook fails, the commit is blocked.

```yaml
repos:
  - repo: https://github.com/gitleaks/gitleaks        # blocks commits containing secrets
  - repo: https://github.com/antonbabenko/pre-commit-terraform
    hooks:
      - id: terraform_fmt        # auto-formats .tf files
      - id: terraform_validate   # catches syntax errors before they reach git
      - id: terraform_tfsec      # static analysis for IaC security misconfigurations
```

This catches three categories of error before they enter the repository:

| Hook | What it catches |
|---|---|
| gitleaks | Hardcoded secrets (API keys, passwords, private keys) |
| terraform_fmt | Inconsistent formatting (tabs vs spaces, alignment) |
| terraform_validate | Invalid HCL syntax or undefined references |
| terraform_tfsec | Security misconfigurations (open ports, missing encryption, etc.) |

To install: `pip install pre-commit && pre-commit install`

---

### `.gitignore` — what never enters version control

```gitignore
*.tfstate          # contains plaintext secrets and infrastructure details
*.tfvars           # contains your SSH key and other secrets
images/            # binary files (qcow2, ISO) — large, OS-specific
pools/             # runtime files generated by Terraform — not source
.terraform/        # downloaded provider plugins — reproducible via init
```

The principle: track *instructions*, not *results*. The `.tf` files are the instructions. State files, disk images, and downloaded providers are results — they can always be regenerated and must not be shared.

---

### `terraform.tfvars.example` — safe secrets template

`.tfvars` files are gitignored, so new users would not know what variables to set. The `.example` file documents the shape of the secrets file without containing real values:

```hcl
ssh_authorized_key = "ssh-ed25519 AAAA..."
```

Workflow: `cp terraform.tfvars.example terraform.tfvars` then fill in real values. The `.example` file is committed; the real `.tfvars` file is not.

---

## 7. The module system

### Why modules exist

A module is a directory containing `.tf` files that can be called as a unit, like a function in programming. The main reasons to extract a module:

1. **Reuse** — call the same definition multiple times with different inputs
2. **Encapsulation** — hide internal complexity behind a clean interface (inputs/outputs)
3. **Composability** — combine modules to build larger systems

Without modules, provisioning three VMs means copy-pasting the same 50 lines three times. With a module, it is three `module` blocks with different `vm_name` values.

### Root module vs child module

Every Terraform configuration has a **root module** — the directory where you run `terraform apply`. In this project, that is the repository root.

**Child modules** live in subdirectories and are called by the root module (or by other child modules). They cannot be run directly with `terraform apply`.

```
root module (.)          ← where you run terraform commands
  └── calls modules/kvm-vm/   ← child module
```

### `modules/kvm-vm/`

This module encapsulates one complete VM definition. Its interface:

**Inputs (variables.tf):**

| Variable | Required | Description |
|---|---|---|
| `vm_name` | yes | Domain name |
| `vm_hostname` | yes | Guest hostname |
| `pool_name` | yes | Which storage pool to use |
| `base_volume_id` | yes | ID of the backing image |
| `network_id` | yes | Which network to attach to |
| `ssh_authorized_key` | yes | SSH public key |
| `cloud_init_template` | yes | Path to user-data template |
| `cloud_init_meta_template` | yes | Path to meta-data template |
| `vm_memory` | no (2048) | RAM in MB |
| `vm_vcpu` | no (2) | CPU count |
| `vm_disk_bytes` | no (20 GiB) | Disk size |

Notice that the module does **not** create a network or storage pool — it *receives* their IDs as inputs. This is intentional: shared infrastructure (the network, the pool, the base image) is created once by the root module and passed into each VM module. The module only owns what is unique to one VM instance.

**To use the module for multiple VMs:**

```hcl
module "lab_nodes" {
  for_each = toset(["node-01", "node-02", "node-03"])
  source   = "./modules/kvm-vm"

  vm_name                  = each.key
  vm_hostname              = each.key
  pool_name                = libvirt_pool.lab_pool.name
  base_volume_id           = libvirt_volume.base_image.id
  network_id               = libvirt_network.lab_net.id
  ssh_authorized_key       = var.ssh_authorized_key
  cloud_init_template      = "${path.module}/cloud-init.yml.tpl"
  cloud_init_meta_template = "${path.module}/cloud-init-meta.yml"
}
```

`for_each` iterates over the set and creates one module instance per element. Terraform tracks each as `module.lab_nodes["node-01"]`, `module.lab_nodes["node-02"]`, etc. Adding `"node-04"` to the set on the next apply creates only that new VM; the others are untouched.

---

## 8. Resource dependency graph

Terraform builds a directed acyclic graph (DAG) from resource references and executes resources in topological order (parallelising where possible).

```
libvirt_network.lab_net
    │
    └──► libvirt_domain.lab_vm
              ▲           ▲
              │           │
  libvirt_volume.main_disk  libvirt_cloudinit_disk.init
              ▲
              │
  libvirt_volume.base_image
              ▲
              │
  libvirt_pool.lab_pool
```

Reading bottom-up: the pool must exist before volumes, the base image before the main disk, and the network and disks before the VM. Terraform computes this automatically from the `pool =`, `base_volume_id =`, and `network_id =` references in the code.

---

## 9. Storage: two directories, two roles

```
images/                         pools/
  Rocky-8-GenericCloud.qcow2      Rocky-8-GenericCloud.qcow2   ← imported copy
  (source, downloaded manually)   lab-vm-01-disk.qcow2         ← VM writes here
                                  lab-vm-01-cloudinit.iso       ← cloud-init config
```

| Directory | Owner | Purpose | Persists across destroy? |
|---|---|---|---|
| `images/` | You | Source images — downloaded once, referenced by Terraform | Yes |
| `pools/` | Terraform/libvirt | Runtime files — created on apply, deleted on destroy | No |

Both directories are gitignored because they contain binary files that have no place in version control.

The copy-on-write relationship:

```
images/Rocky-8.qcow2   (never written to)
        │
        └── pools/Rocky-8.qcow2   (libvirt import, read-only backing)
                │
                └── pools/lab-vm-01-disk.qcow2   (thin diff layer, VM writes here)
```

---

## 10. How cloud-init works

Cloud-init is the industry-standard mechanism for configuring Linux cloud images on first boot. Every major cloud provider (AWS, GCP, Azure) uses it. Understanding it here means you understand VM provisioning everywhere.

```
VM boots
  → kernel mounts the cloud-init ISO (attached as a virtual CD-ROM)
  → cloud-init reads user-data (cloud-init.yml.tpl rendered) and meta-data
  → cloud-init runs in stages:
      1. network  — bring up networking
      2. config   — create users, write files, set hostname
      3. final    — run commands, install packages, reboot if needed
  → VM is ready; SSH is accessible with the injected key
```

The two documents:

| File | Purpose | Changes often? |
|---|---|---|
| `cloud-init.yml.tpl` | What the VM should look like (users, packages, timezone) | When you add software or users |
| `cloud-init-meta.yml` | Who this VM is (hostname, instance ID) | Every new VM instance |

Separating them allows you to share the same user-data template across many VMs while giving each a unique identity.

---

## 11. Security model

| Concern | Mechanism |
|---|---|
| No secrets in git | `.gitignore` excludes `.tfvars`; SSH key supplied via env var or gitignored file |
| No secrets in tracked files | `cloud-init.yml.tpl` uses `${ssh_key}` template var, not a hardcoded key |
| SSH hardened | `ssh_pwauth: false` (key only), `disable_root: true` |
| Least privilege sudo | Password required for sudo |
| State file protection | `chmod 600` applied by `make apply` via `state-secure` target |
| Pre-commit scanning | gitleaks blocks accidental key commits; tfsec catches IaC misconfigurations |
| Network isolation | Dedicated NAT network, not the shared libvirt default |
| VNC | Provider does not support VNC passwords; mitigate by firewalling ports 5900–5999 on the host |

---

## 12. Scaling from one VM to many

The progression this project supports:

**Stage 1 — one VM (current root module)**
```
terraform apply        # creates one VM with defaults
```

**Stage 2 — one VM, customised**
```bash
terraform apply -var vm_name=test-node -var vm_memory=4096
```

**Stage 3 — multiple identical VMs via the module**
```hcl
module "cluster" {
  for_each       = toset(["node-01", "node-02", "node-03"])
  source         = "./modules/kvm-vm"
  vm_name        = each.key
  vm_hostname    = each.key
  vm_memory      = 4096
  pool_name      = libvirt_pool.lab_pool.name
  base_volume_id = libvirt_volume.base_image.id
  network_id     = libvirt_network.lab_net.id
  ssh_authorized_key       = var.ssh_authorized_key
  cloud_init_template      = "${path.module}/cloud-init.yml.tpl"
  cloud_init_meta_template = "${path.module}/cloud-init-meta.yml"
}
```

**Stage 4 — remote state backend**

As the team or number of machines grows, local state becomes a single point of failure. Moving to a shared backend (Terraform Cloud, S3+DynamoDB, MinIO) allows multiple people to collaborate without stomping on each other's state:

```hcl
terraform {
  backend "s3" {
    bucket   = "my-tfstate"
    key      = "kvm-lab/terraform.tfstate"
    region   = "us-east-1"
    encrypt  = true
  }
}
```

---

## 13. Key Terraform concepts illustrated by this project

| Concept | Where to see it |
|---|---|
| Provider version locking | `main.tf` — `required_providers` block |
| Resource references creating implicit dependencies | `main.tf` — `base_volume_id = libvirt_volume.base_image.id` |
| Template rendering at plan time | `main.tf` — `templatefile()` for cloud-init |
| Sensitive variables (masked in output) | `variables.tf` — `sensitive = true` on `ssh_authorized_key` |
| Built-in functions | `main.tf` — `basename()`, `templatefile()`; `outputs.tf` — `try()` |
| Module inputs and outputs | `modules/kvm-vm/variables.tf` and `outputs.tf` |
| for_each on a module | Multi-VM example in `README.md` |
| Path built-ins | `${path.module}` in `main.tf` cloud-init block |

---

## 14. Suggested learning path

If you are new to Terraform or IaC, work through this project in this order:

1. **Read `variables.tf`** — understand what the knobs are before looking at the machinery
2. **Read `main.tf` top to bottom** — trace each resource and how it references the previous one
3. **Run `terraform plan`** (with a dummy `TF_VAR_ssh_authorized_key`) — read the plan output and map each action to a resource block
4. **Read `cloud-init.yml.tpl`** — understand what happens inside the VM after it boots
5. **Run `terraform apply`** and inspect the result with `virsh list --all`, `virsh net-list`, `virsh vol-list lab-pool`
6. **Read `outputs.tf`** — run `terraform output` and observe the values
7. **Read `modules/kvm-vm/`** — compare it to the root `main.tf`; notice what moved in, what stayed out
8. **Try adding a second VM** using the module and `for_each`
9. **Run `make scan`** — read any tfsec findings and look up the relevant documentation
10. **Add a new variable** (e.g. `vm_user`) and wire it through cloud-init — this exercises the full variable → template → guest path
