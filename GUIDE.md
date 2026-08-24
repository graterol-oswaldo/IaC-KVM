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
12. [One variable, four shapes: single VM, multi-VM, single-disk, multi-disk](#12-one-variable-four-shapes-single-vm-multi-vm-single-disk-multi-disk)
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

This project is a minimal, concrete IaC example: one configuration file set that reliably produces the same KVM virtual machine(s) — one or many, each with as many disks as it needs — on any compatible Linux host.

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
├── main.tf                    # Shared lab infra (network, pool, base image) + one module call per VM
├── variables.tf               # All input variables — `vms` drives VM count and per-VM disks
├── outputs.tf                 # Values exposed after apply (the "what to report")
├── cloud-init.yml.tpl         # Guest first-boot configuration template
├── cloud-init-meta.yml        # Guest instance identity (hostname)
├── Makefile                   # Convenience targets wrapping terraform/virsh commands
├── .pre-commit-config.yaml    # Git hooks: secret scanning + IaC linting
├── .gitignore                 # Files that must never enter version control
├── terraform.tfvars.example   # Template for your local (gitignored) variable values
├── images/                    # Source OS images (downloaded manually, gitignored)
├── pools/                     # Runtime disks managed by libvirt (gitignored)
└── modules/
    └── kvm-vm/                # Reusable module: one complete VM, with its own disk(s)
        ├── main.tf
        ├── variables.tf
        └── outputs.tf
```

The three-file pattern (`main.tf` + `variables.tf` + `outputs.tf`) appears at every level — root and module. This is the Terraform convention for organising a configuration unit.

Unlike the project's earlier iterations, **the root module never declares a `libvirt_domain` or a VM disk directly.** It only creates the infrastructure every VM shares (network, storage pool, base image) and then calls `modules/kvm-vm` once per entry in `var.vms`. Whether you're running one VM or ten, with one disk or five, the root module's code never changes — only the value of `vms` does.

---

## 5. The Terraform execution model

Understanding what happens when you run `terraform apply` makes every file's purpose clear.

```
1. INIT     terraform reads main.tf, downloads the libvirt provider plugin,
            and resolves modules/kvm-vm/ as a child module
2. PLAN     terraform reads current state (terraform.tfstate) and calls the
            libvirt API to see what exists; it then diffs desired vs actual
3. APPLY    terraform executes the plan in dependency order:
              a. create libvirt_network.lab_net
              b. create libvirt_pool.lab_pool
              c. create libvirt_volume.base_image        (depends on pool)
              d. for each entry in var.vms, instantiate modules/kvm-vm,
                 which in turn:
                   i.   creates libvirt_volume.main_disk       (depends on base_image)
                   ii.  creates libvirt_volume.additional_disks (one per extra disk, if any)
                   iii. creates libvirt_cloudinit_disk.init
                   iv.  creates libvirt_domain.vm               (depends on i-iii + network)
4. STATE    terraform writes a JSON record of everything it created to
            terraform.tfstate — this is how it knows what to update or destroy later
```

Terraform automatically resolves the order from the references in your code. You declare *what* you want; Terraform works out *in what order* to create it. Step 3d repeats once per element of `var.vms` — one VM in the list means one iteration, five VMs mean five parallel-where-possible iterations, all running the same module code.

---

## 6. File-by-file breakdown

### `main.tf` — resources

This is the core of the configuration. Every `resource` block tells Terraform to manage one real thing, and the single `module` block fans out to one VM per entry in `var.vms`.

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

#### The shared resources (created once, regardless of how many VMs)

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

Creates an isolated NAT network dedicated to this lab. VMs inside it can reach the internet (via the host's NAT), but are not exposed to the LAN. Every VM created by the `vms` list attaches to this same network.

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

A storage pool is a directory that libvirt manages as a container for disk images. Terraform creates the directory, registers it with libvirt, and all disk resources — the base image, every VM's OS disk, and every VM's additional disks — reference it by name. This decouples disk locations from disk definitions.

**3. `libvirt_volume.base_image` — backing image**

```hcl
resource "libvirt_volume" "base_image" {
  name   = basename(var.base_image_path)
  pool   = libvirt_pool.lab_pool.name
  source = var.base_image_path
  format = "qcow2"
}
```

This imports the cloud image from `images/` into the storage pool once. The result is a read-only base volume that every VM's OS disk uses as its copy-on-write backing store — no VM writes directly to it.

`basename()` is a Terraform built-in function that extracts the filename from a path string (e.g. `"./images/Rocky-8.qcow2"` → `"Rocky-8.qcow2"`).

#### The per-VM resource: one `module` block, fanned out by `for_each`

```hcl
module "lab_nodes" {
  for_each = { for vm in var.vms : vm.name => vm }
  source   = "./modules/kvm-vm"

  vm_name                  = each.value.name
  vm_hostname              = coalesce(each.value.hostname, each.value.name)
  vm_memory                = each.value.memory
  vm_vcpu                  = each.value.vcpu
  vm_disk_bytes            = each.value.disk_bytes
  additional_disks         = each.value.additional_disks
  pool_name                = libvirt_pool.lab_pool.name
  base_volume_id           = libvirt_volume.base_image.id
  network_id               = libvirt_network.lab_net.id
  ssh_authorized_key       = var.ssh_authorized_key
  cloud_init_template      = "${path.module}/cloud-init.yml.tpl"
  cloud_init_meta_template = "${path.module}/cloud-init-meta.yml"
}
```

This single block replaces what used to be four separate resources (`main_disk`, `additional_disks`, `cloudinit_disk`, `domain`) declared directly in root `main.tf`. Everything VM-specific now lives inside `modules/kvm-vm` (covered in [section 7](#7-the-module-system)); root `main.tf` only owns what all VMs share.

A few things worth noticing:

- `for_each = { for vm in var.vms : vm.name => vm }` converts the `vms` **list** into a **map keyed by name**. Terraform's `for_each` requires a map or set of strings, not a list — this comprehension is the idiomatic way to turn "a list of objects with a unique field" into that map.
- **Keying by `vm.name` (not by list index) matters.** If `for_each` were keyed by position (`0`, `1`, `2`, …), removing the first VM from the list would shift every other VM into a different key — and Terraform would read that as "destroy VM at index 1, create a new VM at index 1", even though conceptually nothing about that VM changed. Keying by name means each VM's Terraform address (`module.lab_nodes["lab-vm-02"]`) is stable no matter what else is added, removed, or reordered in the list. The same reasoning applies one level down, to `additional_disks` inside the module.
- `coalesce(each.value.hostname, each.value.name)` returns the first non-null argument. Since `hostname` is `optional(string)` with no default (i.e. `null` unless set), this means "use the hostname if the VM entry specified one, otherwise fall back to the name" — without needing an `if`/`else`.
- Adding a second entry to `var.vms` does not touch the first VM's state at all; Terraform diffs `for_each` maps key by key.

---

### `variables.tf` — inputs

Variables make a configuration reusable. Instead of hardcoding values in `main.tf`, you declare them here and Terraform prompts for or substitutes them at runtime.

The variable that matters most in this project is `vms`:

```hcl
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
    { name = "lab-vm-01" }
  ]
}
```

This is a **structural type** — a list of objects, each with a fixed shape. A few Terraform features work together here:

- `optional(type)` marks an object attribute as not required. If the caller omits it, the value is `null` (like `hostname` above).
- `optional(type, default)` — the two-argument form — marks the attribute optional **and** gives it a fallback value when omitted, instead of `null`. `memory`, `vcpu`, `disk_bytes`, and `additional_disks` all use this form, so a `vms` entry as small as `{ name = "lab-vm-01" }` is valid: every other field is filled in automatically.
- Nesting `additional_disks` as its own `optional(list(object({...})), [])` inside the `vms` object means disk count is a **per-VM** property, not a global one — one node in a multi-VM lab can have three extra disks while its neighbour has none.

This single variable is what makes single-VM, multi-VM, single-disk, and multi-disk **the same configuration surface** instead of four different code paths — see [section 12](#12-one-variable-four-shapes-single-vm-multi-vm-single-disk-multi-disk) for the full comparison.

Every variable has three optional attributes:
- `description` — shown in `terraform plan` output and documentation
- `type` — enforced by Terraform (`string`, `number`, `bool`, `list(...)`, `map(...)`, `object(...)`)
- `default` — if absent, the variable is *required* and must be supplied by the caller

Variables without defaults force the caller to make a deliberate choice. `ssh_authorized_key` has no default intentionally — there is no sensible universal value for it.

**How values are supplied (in order of precedence, highest first):**

1. `-var` flag on the command line: `terraform apply -var-file=my.tfvars`
2. Environment variable: `export TF_VAR_ssh_authorized_key=...`
3. `terraform.tfvars` or `*.auto.tfvars` file (gitignored)
4. The `default` value in `variables.tf`

Note that `-var` and `TF_VAR_` work cleanly for simple scalar variables (strings, numbers), but `vms` is a complex nested structure — in practice you'll set it in `terraform.tfvars` rather than trying to express it on the command line.

---

### `outputs.tf` — outputs

After `terraform apply`, outputs display values and make them queryable:

```bash
terraform output vm_ip           # prints the primary (first) VM's IP
terraform output -raw vm_ip      # prints just the value, no formatting
terraform output ssh_command     # prints the ready-to-use SSH command for the primary VM
terraform output vm_ips          # prints a map of every VM name to its IP
terraform output ssh_commands    # prints a map of every VM name to its SSH command
```

Because `var.vms` can describe one VM or many, `outputs.tf` exposes both shapes at once:

```hcl
locals {
  primary_vm_name = sort(keys(module.lab_nodes))[0]
}

output "vm_name" {
  value = local.primary_vm_name
}

output "vm_ip" {
  value = module.lab_nodes[local.primary_vm_name].vm_ip
}

output "vm_ips" {
  value = {
    for name, node in module.lab_nodes :
    name => node.vm_ip
  }
}
```

- `local.primary_vm_name` picks a deterministic "first" VM (alphabetically sorted) out of the `module.lab_nodes` map, so single-VM workflows (`make ssh`, `make console`) keep working unmodified even though the underlying config now always supports many VMs.
- The `for name, node in module.lab_nodes : name => node.vm_ip` expression is a **for-expression over a map**, producing a new map — this is how one module instantiated N times becomes one output containing all N results.

Outputs also allow one Terraform configuration to consume values from another. In this project, `libvirt_pool.lab_pool.name`, `libvirt_volume.base_image.id`, and `libvirt_network.lab_net.id` are passed as *inputs* into every `modules/kvm-vm` instance — that's the reverse direction (root → module), visible in the `module "lab_nodes"` block in `main.tf`.

The `try()` function is Terraform's graceful fallback: `try(expr, "fallback")` returns `"fallback"` if `expr` throws an error (e.g. if the IP has not been assigned yet). You'll find it inside `modules/kvm-vm/outputs.tf`, which is where the actual `libvirt_domain` attributes are read from.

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

**Important limitation:** this template is shared, unmodified, by every VM created via `modules/kvm-vm` — including ones with `additional_disks`. It has no `disk_setup`, `fs_setup`, or `mounts` sections, so extra disks arrive at the guest as raw, unpartitioned block devices (`/dev/vdb`, `/dev/vdc`, …). Cloud-init does not format or mount them automatically; that step is currently manual, done inside the guest after boot (or via a follow-up Ansible/config-management run). This is a known gap, not an oversight — automating it would mean templating this file per-VM with the disk list, which is a reasonable next enhancement but adds real complexity (device-path assumptions, idempotency on re-apply) that hasn't been taken on yet.

---

### `cloud-init-meta.yml` — instance identity

```yaml
instance-id: ${hostname}
local-hostname: ${hostname}
```

The *meta-data* document tells cloud-init the identity of this instance. `instance-id` is used by cloud-init to decide whether it has already run on this machine — if the ID changes, cloud-init re-runs. `local-hostname` sets the machine's hostname at boot.

These are kept in a separate file from user-data because they serve a different purpose and change independently — the same user-data template is reused for every VM in `var.vms`, but each one needs its own hostname/instance-id, computed from `each.value.name`/`each.value.hostname` inside the module.

---

### `Makefile` — developer ergonomics

The Makefile is not part of Terraform. It is a shell-level convenience layer that wraps common command sequences:

```makefile
apply:
    terraform apply
    $(MAKE) state-secure     # automatically tighten state file permissions after every apply
```

`$(MAKE) state-secure` calls the `state-secure` target recursively, ensuring state files are always `0600` after any apply — even if you forget to run it manually.

`make ssh` and `make console` use the `vm_ip`/`vm_name` outputs, which — as covered above — resolve to the *primary* (first, alphabetically) VM even when `var.vms` describes several. For any VM beyond the first, use `terraform output ssh_commands` and pick the entry you need.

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

`.tfvars` files are gitignored, so new users would not know what variables to set. The `.example` file documents the shape of the secrets file — including several commented-out `vms` examples for single-VM, single-disk, multi-disk, and multi-VM setups — without containing real values:

```hcl
ssh_authorized_key = "ssh-ed25519 AAAA..."

# vms = [
#   { name = "lab-vm-01" }
# ]
```

Workflow: `cp terraform.tfvars.example terraform.tfvars` then fill in real values. The `.example` file is committed; the real `.tfvars` file is not.

---

## 7. The module system

### Why modules exist

A module is a directory containing `.tf` files that can be called as a unit, like a function in programming. The main reasons to extract a module:

1. **Reuse** — call the same definition multiple times with different inputs
2. **Encapsulation** — hide internal complexity behind a clean interface (inputs/outputs)
3. **Composability** — combine modules to build larger systems

Without a module, provisioning three VMs — each potentially with its own disks — would mean copy-pasting the same 50+ lines of `libvirt_volume`/`libvirt_cloudinit_disk`/`libvirt_domain` blocks per VM, with disk `for_each` blocks duplicated inside each copy. With a module, it is one `module` block with a `for_each` over `var.vms` (see [section 6](#6-file-by-file-breakdown)).

### Root module vs child module

Every Terraform configuration has a **root module** — the directory where you run `terraform apply`. In this project, that is the repository root.

**Child modules** live in subdirectories and are called by the root module (or by other child modules). They cannot be run directly with `terraform apply`.

```
root module (.)          ← where you run terraform commands
  └── calls modules/kvm-vm/   ← child module, once per var.vms entry
```

### `modules/kvm-vm/`

This module encapsulates **one complete VM definition, including its own disks**. Its interface:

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
| `vm_disk_bytes` | no (20 GiB) | Main OS disk size |
| `additional_disks` | no (`[]`) | List of `{ name, size }` extra writable disks |

Notice that the module does **not** create a network or storage pool — it *receives* their IDs as inputs. This is intentional: shared infrastructure (the network, the pool, the base image) is created once by the root module and passed into each VM module. The module only owns what is unique to one VM instance: its OS disk, its extra disks, its cloud-init ISO, and the domain itself.

**Resources inside the module (main.tf):**

```hcl
resource "libvirt_volume" "main_disk" { ... }        # the OS disk — always exactly one

resource "libvirt_volume" "additional_disks" {         # zero or more extra disks
  for_each = { for disk in var.additional_disks : disk.name => disk }
  name     = "${var.vm_name}-${each.value.name}.qcow2"
  pool     = var.pool_name
  size     = each.value.size
  format   = "qcow2"
}

resource "libvirt_cloudinit_disk" "init" { ... }

resource "libvirt_domain" "vm" {
  ...
  disk {
    volume_id = libvirt_volume.main_disk.id
  }

  dynamic "disk" {                                     # one <disk> block per additional disk
    for_each = libvirt_volume.additional_disks
    content {
      volume_id = disk.value.id
    }
  }
  ...
}
```

Two patterns worth internalising here, since they're what makes disk count flexible without any conditional logic:

- **`for_each` on `libvirt_volume.additional_disks`, keyed by `disk.name`** — same reasoning as the module-level `for_each` in root `main.tf`: keying by name (not list position) means adding, removing, or reordering an entry in one VM's `additional_disks` list only affects that specific disk's resource address, never its siblings.
- **`dynamic "disk"` block on the domain** — a `dynamic` block lets you generate a variable number of nested blocks (here, `disk { ... }`) from a collection, instead of writing a fixed number of them. When `additional_disks` is empty, this generates zero extra `disk` blocks — the domain ends up with only its main disk, identical to a VM that never declared any extra disks. When it has three entries, it generates three. The domain resource's shape adapts to the data; the `.tf` code itself never changes.

**How the module is actually invoked** (this used to be a hypothetical example in this guide — it is now the real code in root `main.tf`):

```hcl
module "lab_nodes" {
  for_each = { for vm in var.vms : vm.name => vm }
  source   = "./modules/kvm-vm"

  vm_name                  = each.value.name
  vm_hostname              = coalesce(each.value.hostname, each.value.name)
  vm_memory                = each.value.memory
  vm_vcpu                  = each.value.vcpu
  vm_disk_bytes            = each.value.disk_bytes
  additional_disks         = each.value.additional_disks
  pool_name                = libvirt_pool.lab_pool.name
  base_volume_id           = libvirt_volume.base_image.id
  network_id               = libvirt_network.lab_net.id
  ssh_authorized_key       = var.ssh_authorized_key
  cloud_init_template      = "${path.module}/cloud-init.yml.tpl"
  cloud_init_meta_template = "${path.module}/cloud-init-meta.yml"
}
```

`for_each` iterates over the `vms`-derived map and creates one module instance per element. Terraform tracks each as `module.lab_nodes["lab-vm-01"]`, `module.lab_nodes["lab-vm-02"]`, etc. Adding a `"lab-vm-04"` entry to `var.vms` on the next apply creates only that new VM (and its disks); the others are untouched.

---

## 8. Resource dependency graph

Terraform builds a directed acyclic graph (DAG) from resource references and executes resources in topological order (parallelising where possible).

```
libvirt_network.lab_net
    │
libvirt_pool.lab_pool
    │
    └──► libvirt_volume.base_image
              │
              ├──────────────────────────────────────────────┐
              ▼                                               ▼
    module.lab_nodes["lab-vm-01"]                  module.lab_nodes["lab-vm-02"]
     │                                                │
     ├─ libvirt_volume.main_disk                      ├─ libvirt_volume.main_disk
     ├─ libvirt_volume.additional_disks["data1"]       │  (no additional_disks entries)
     ├─ libvirt_cloudinit_disk.init                    ├─ libvirt_cloudinit_disk.init
     └─ libvirt_domain.vm  ◄── depends on the three     └─ libvirt_domain.vm  ◄── depends on
        resources above + libvirt_network.lab_net          main_disk + libvirt_network.lab_net
```

Reading top-down: the pool must exist before the base image, the base image before any VM's main disk, and each VM's own disks + the shared network before that VM's domain. Terraform computes this automatically from the `pool =`, `base_volume_id =`, and `network_id =` references in the code. Crucially, the two `module.lab_nodes[...]` subtrees are **independent of each other** — Terraform can create `lab-vm-01` and `lab-vm-02` in parallel, and a change to one VM's `additional_disks` list never touches the other VM's graph.

---

## 9. Storage: two directories, two roles

```
images/                         pools/
  Rocky-8-GenericCloud.qcow2      Rocky-8-GenericCloud.qcow2   ← imported copy
  (source, downloaded manually)   lab-vm-01-disk.qcow2         ← VM 1's OS disk
                                  lab-vm-01-data1.qcow2         ← VM 1's extra disk
                                  lab-vm-01-cloudinit.iso       ← VM 1's cloud-init config
                                  lab-vm-02-disk.qcow2         ← VM 2's OS disk
                                  lab-vm-02-cloudinit.iso       ← VM 2's cloud-init config
```

| Directory | Owner | Purpose | Persists across destroy? |
|---|---|---|---|
| `images/` | You | Source images — downloaded once, referenced by Terraform | Yes |
| `pools/` | Terraform/libvirt | Runtime files — created on apply, deleted on destroy | No |

Both directories are gitignored because they contain binary files that have no place in version control.

The copy-on-write relationship (per VM, per disk):

```
images/Rocky-8.qcow2   (never written to)
        │
        └── pools/Rocky-8.qcow2   (libvirt import, read-only backing, shared by every VM)
                │
                └── pools/lab-vm-01-disk.qcow2   (thin diff layer, VM writes here)
```

Additional disks (`pools/lab-vm-01-data1.qcow2`, etc.) do **not** have a base image — they're created blank at the requested size, since there's no "backing image" concept for a data disk the way there is for the OS disk.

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
  → any additional disks are present as raw block devices, unformatted (see note below)
```

The two documents:

| File | Purpose | Changes often? |
|---|---|---|
| `cloud-init.yml.tpl` | What the VM should look like (users, packages, timezone) | When you add software or users |
| `cloud-init-meta.yml` | Who this VM is (hostname, instance ID) | Every new VM instance |

Separating them allows you to share the same user-data template across many VMs while giving each a unique identity.

**Extra disks are not part of this flow yet.** As noted in the `cloud-init.yml.tpl` section above, `additional_disks` only guarantees the block device is attached to the domain — it does not partition, format, or mount it. If you need that automated, the natural place to add it is a `disk_setup`/`fs_setup`/`mounts` section rendered per-VM from its own `additional_disks` list, rather than the single static template used today.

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
| Network isolation | Dedicated NAT network, shared by all VMs in `var.vms`, not the shared libvirt default |
| VNC | Provider does not support VNC passwords; mitigate by firewalling ports 5900–5999 on the host |

---

## 12. One variable, four shapes: single VM, multi-VM, single-disk, multi-disk

Earlier versions of this project had a different `.tf` file (and a different `vm_name`/`vm_names` variable) for each of these:

- one VM, one disk
- one VM, several disks
- several VMs, one disk each

That meant three overlapping, diverging code paths to maintain. This project collapses all of them into a single `vms` variable — the shape of the deployment is data, not code.

**Single VM, single disk (the default if `vms` is omitted):**
```hcl
vms = [
  { name = "lab-vm-01" }
]
```

**Single VM, multiple disks:**
```hcl
vms = [
  {
    name = "lab-vm-01"
    additional_disks = [
      { name = "data1", size = 10737418240 }, # 10 GiB
      { name = "data2", size = 53687091200 }, # 50 GiB
    ]
  }
]
```

**Multiple VMs, each with its own memory/vcpu/disks:**
```hcl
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

Apply any of the three and inspect the plan — you'll see the same `module.lab_nodes["..."]` / `libvirt_volume.additional_disks["..."]` resource addresses described in [section 6](#mainf--resources) and [section 7](#7-the-module-system), just with a different number of instances. Nothing about `main.tf`, `modules/kvm-vm/main.tf`, or `outputs.tf` changes between these three scenarios.

**Beyond this project — a remote state backend.** As the team or number of machines grows, local state (`terraform.tfstate` on disk) becomes a single point of failure and a merge-conflict hazard. Moving to a shared backend (Terraform Cloud, S3+DynamoDB, MinIO) allows multiple people to collaborate without stomping on each other's state:

```hcl
terraform {
  backend "s3" {
    bucket  = "my-tfstate"
    key     = "kvm-lab/terraform.tfstate"
    region  = "us-east-1"
    encrypt = true
  }
}
```

This is unrelated to the `vms` variable — it's an orthogonal scaling concern (state storage vs. resource shape) worth knowing about once you outgrow a single laptop running local state.

---

## 13. Key Terraform concepts illustrated by this project

| Concept | Where to see it |
|---|---|
| Provider version locking | `main.tf` — `required_providers` block |
| Resource references creating implicit dependencies | `main.tf` — `base_volume_id = libvirt_volume.base_image.id` |
| Template rendering at plan time | `modules/kvm-vm/main.tf` — `templatefile()` for cloud-init |
| Sensitive variables (masked in output) | `variables.tf` — `sensitive = true` on `ssh_authorized_key` |
| Structural types with optional attributes and defaults | `variables.tf` — `optional(type)` and `optional(type, default)` inside the `vms` object |
| `for_each` on a map derived from a list, keyed by a stable field | `main.tf` — `for_each = { for vm in var.vms : vm.name => vm }`; `modules/kvm-vm/main.tf` — same pattern for `additional_disks` |
| `dynamic` blocks for a variable number of nested blocks | `modules/kvm-vm/main.tf` — `dynamic "disk"` on `libvirt_domain.vm` |
| Built-in functions | `main.tf` — `basename()`, `coalesce()`; `outputs.tf` — `try()`, for-expressions over maps |
| Module inputs and outputs | `modules/kvm-vm/variables.tf` and `outputs.tf` |
| Path built-ins | `${path.module}` in `main.tf`'s cloud-init block |

---

## 14. Suggested learning path

If you are new to Terraform or IaC, work through this project in this order:

1. **Read `variables.tf`**, focusing on the `vms` object type — understand what the knobs are before looking at the machinery
2. **Read root `main.tf` top to bottom** — trace the shared resources (network, pool, base image), then the single `module "lab_nodes"` block and how `for_each` turns `var.vms` into one instance per VM
3. **Run `terraform plan`** (with a dummy `TF_VAR_ssh_authorized_key`, and the default single-VM `vms`) — read the plan output and map each action to a resource block
4. **Read `modules/kvm-vm/main.tf`** — this is where the actual disks and domain live; compare it to what root `main.tf` used to contain
5. **Read `cloud-init.yml.tpl`** — understand what happens inside the VM after it boots, and why additional disks aren't mounted automatically
6. **Run `terraform apply`** and inspect the result with `virsh list --all`, `virsh net-list`, `virsh vol-list lab-pool`
7. **Read `outputs.tf`** — run `terraform output` and observe both the singular (`vm_ip`) and plural (`vm_ips`) forms
8. **Try adding a second entry to `vms`** — re-plan and notice only the new VM is added, the first one shows no changes
9. **Try adding `additional_disks` to one VM entry** — re-plan and notice only that VM gains a disk; confirm inside the guest with `lsblk` that it shows up unformatted
10. **Run `make scan`** — read any tfsec findings and look up the relevant documentation
11. **Extend the project**: template `cloud-init.yml.tpl` per-VM to add `disk_setup`/`mounts` driven by each VM's `additional_disks` list — this exercises the full variable → module → template → guest path, and closes the one gap called out in this guide
