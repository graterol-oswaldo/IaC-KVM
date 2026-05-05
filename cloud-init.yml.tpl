#cloud-config
users:
  - name: rocky
    sudo: ALL=(ALL:ALL) ALL
    groups: users, admin, wheel
    shell: /bin/bash
    ssh_authorized_keys:
      - ${ssh_key}

ssh_pwauth: false
disable_root: true

# Update packages on first boot
package_update: true
package_upgrade: true

# Install essential packages
packages:
  - qemu-guest-agent
  - vim
  - curl
  - wget

# Set timezone
timezone: Europe/Madrid

# Reboot if required after updates
power_state:
  mode: reboot
  condition: true
