# ADR-007: ext4 with LVM-thin on a single SSD

- Date: October 2026
- Status: accepted

## Context

The PC has a single 512 GB SSD and (at the time) 32 GB of RAM. The dedicated-server variant of the guide used a ZFS mirror on two disks.

## Decision

Proxmox installed on ext4, VM disks on LVM-thin (`local-lvm`).

## Consequences

With a single disk, ZFS would not provide its mirror and would use RAM for its cache. A second SSD will be added as extra storage. The Terraform `datastore` variable is `local-lvm`.
