# Phase 3: Images and bootstrap

Goal: turn official cloud images into Proxmox templates that any VM can be cloned from, configured at first boot by cloud-init, with no installer and no console. Later in this phase, Terraform gets its own Proxmox token and creates the core VMs from these templates.

Same format as the earlier phases: each step has a *Why*, a *Threat* and a *Think* question. Record each checkpoint in [journal.md](journal.md).

**Status (2026-12-11)**: steps 1 to 3 done for Debian 13 (template `9001`). Steps 4 to 6 are planned.

## How it works

```
official cloud image ──verify hash──▶ copy ──virt-customize──▶ golden image
        (Debian)                               (+ guest agent)        │
                                                                      ▼
                                                     qm create + import + qm template
                                                                      │
                     clone ◀──────────────────────────────────────────┘
                       │  cloud-init at first boot: hostname, user, SSH key, IP, disk growth
                       ▼
                   ready VM (no console needed)
```

- A **cloud image** is a minimal, already-installed disk published by the distribution, built for VMs. It replaces the ISO installer.
- **cloud-init** runs inside the VM at first boot and applies per-VM settings that Proxmox passes on a small virtual CD (`ide2`).
- The **template** is read-only and can only be cloned, so every VM starts from the same known disk.

## 1. Download the cloud image and verify it

> **Why**: this image becomes the base of every VM. A corrupted or tampered file would be copied into all of them.
> **Threat**: a modified image (compromised mirror, man-in-the-middle) puts someone else's code in every VM.
> **Think**: the checksum file comes from the same server as the image. What does a matching hash prove, and what does it not prove?

On the host, as root:

```bash
mkdir -p /var/tmp/images && cd /var/tmp/images
wget https://cloud.debian.org/images/cloud/trixie/latest/debian-13-genericcloud-amd64.qcow2
wget https://cloud.debian.org/images/cloud/trixie/latest/SHA512SUMS
sha512sum --check --ignore-missing SHA512SUMS
```

- `genericcloud`: the variant for virtual machines (no drivers for physical hardware), smaller than `generic`.
- `.qcow2`: QEMU's thin disk format.
- `--ignore-missing`: only check the files that were downloaded.

A matching hash proves the file was not corrupted or changed in transit. It does not prove Debian built it: an attacker who controls the server can replace both files. A GPG signature on the checksum list closes that gap, because only Debian holds the signing key.

**Checkpoint**: `debian-13-genericcloud-amd64.qcow2: OK`.

## 2. Bake the guest agent in and create the template

> **Why**: the QEMU guest agent lets Proxmox read the VM's IP address, shut it down cleanly and freeze its disk for consistent backups. Terraform uses it to learn each VM's IP. Installing it once in the image ("golden image") makes every clone ready at first boot, instead of each VM installing it from the Internet.
> **Threat**: identical machine IDs in every clone. They then share DHCP identities and can receive the same IP.
> **Think**: why edit a copy of the image and keep the verified original?

```bash
apt install -y libguestfs-tools
cp debian-13-genericcloud-amd64.qcow2 debian-13.qcow2
virt-customize -a debian-13.qcow2 --install qemu-guest-agent --truncate /etc/machine-id
```

- `virt-customize` edits a disk image without booting it (it runs a small appliance VM in the background). Tradeoff: `libguestfs-tools` adds many packages to the hypervisor.
- `--truncate /etc/machine-id`: each clone generates its own ID at first boot.

Expected warnings, both harmless on Debian: `random seed could not be set`, and the `SELinux relabelling` step (Debian does not use SELinux; AlmaLinux and Rocky do).

Then create the VM and turn it into a template:

```bash
qm create 9001 --name debian-13-template --pool lab \
  --memory 2048 --cores 2 --cpu x86-64-v2-AES --ostype l26 \
  --scsihw virtio-scsi-single --net0 virtio,bridge=vapp,firewall=1 \
  --agent enabled=1 --serial0 socket --vga serial0
qm set 9001 --scsi0 local-lvm:0,import-from=/var/tmp/images/debian-13.qcow2,discard=on,ssd=1
qm set 9001 --ide2 local-lvm:cloudinit --boot order=scsi0
qm template 9001
```

| Option | Reason |
|---|---|
| ID `9001` | Template IDs 9000 to 9003 (Ubuntu, Debian, AlmaLinux, Rocky), far from normal VMs |
| `--pool lab` | The pool that will carry Terraform's permissions |
| `--cpu x86-64-v2-AES` | [ADR-006](adr/006-cpu-x86-64-v2-aes.md): portable, required by RHEL 9 rebuilds |
| `virtio`, `virtio-scsi-single` | Paravirtualized devices: fast, the guest knows it is virtual |
| `bridge=vapp,firewall=1` | Default network for application VMs; the Proxmox firewall applies to the NIC so security groups work on every clone |
| `--serial0 socket --vga serial0` | Cloud images expect a serial console |
| `import-from=...,discard=on,ssd=1` | Copies the image into `local-lvm`; freed blocks in the VM are released in the thin pool |
| `--ide2 local-lvm:cloudinit` | The virtual CD that carries each clone's cloud-init settings |
| `qm template` | Read-only, clone-only. The disk is renamed `base-9001-disk-0` |

**Checkpoint**: `qm config 9001` shows `template: 1`, `cpu: x86-64-v2-AES`, `bridge=vapp,firewall=1` and `scsi0: local-lvm:base-9001-disk-0`.

## 3. Test the template with a throwaway clone

> **Why**: a template is only useful if a clone boots, gets an IP, runs the agent and accepts the admin key without anyone opening a console.
> **Think**: a linked clone shares the template's disk and stores only its changes. What happens to linked clones if the template is deleted?

```bash
qm clone 9001 9101 --name test-debian          # linked clone: instant, for tests only
qm set 9101 --ciuser ops --sshkeys /home/<admin>/.ssh/authorized_keys --ipconfig0 ip=dhcp
qm resize 9101 scsi0 +7G                        # cloud-init grows the partition at boot
qm start 9101
qm agent 9101 ping && echo AGENT OK
qm guest cmd 9101 network-get-interfaces | grep '"ip-address"'
```

From the laptop (`command ssh` bypasses a shell alias that could hide errors):

```bash
command ssh -i ~/.ssh/lab_admin ops@<clone IP>
hostname; df -h /; cloud-init status --long
systemctl is-active qemu-guest-agent; sudo -n true && echo SUDO OK
```

- `ops` is a role account created by cloud-init, not root and not a personal name. Login is by key only, so it has no password, and `sudo` works without one.
- Long-lived VMs are **full** clones (`--full`), independent of the template: deleting a template breaks its linked clones.

Results (2026-12-11): agent OK, `10.20.1.101` from the `vapp` DHCP, hostname `test-debian`, root disk 9.7 GB, `cloud-init status: done` with `errors: []`, guest agent active, `SUDO OK`.

`cloud-init status --long` reports `extended_status: degraded done` only because of a deprecation warning: Proxmox's generated user data still uses the old `user:` key. It is not an error. A custom cloud-init snippet in the newer `users:` format would remove it.

Clean up: `qm stop 9101 && qm destroy 9101 --purge`.

**Checkpoint**: all checks above pass, the test clone is destroyed, template `9001` is kept.

## 4 to 6. Planned

- **4.** Script the build and test for Ubuntu 24.04, AlmaLinux 9 and Rocky 9 (one script per job, same steps as above, SELinux relabel for the RHEL family).
- **5.** Proxmox users, roles and API tokens for Terraform, scoped to the `lab` pool ([ADR-005](adr/005-separate-plan-apply-tokens.md)).
- **6.** Terraform state and the first apply of the core VMs ([ADR-002](adr/002-bootstrap-local-apply.md)).

## Phase 3 exit criteria

- [x] Debian 13 cloud image verified against Debian's published hash
- [x] Template `9001` built with the guest agent and a cloud-init drive
- [x] Test clone: IP by DHCP, agent, SSH key login as `ops`, disk growth, passwordless sudo
- [ ] Ubuntu, AlmaLinux and Rocky templates built and tested by script
- [ ] Terraform tokens created with least privilege
- [ ] Core VMs created by Terraform
- [ ] Journal entry written for each step
