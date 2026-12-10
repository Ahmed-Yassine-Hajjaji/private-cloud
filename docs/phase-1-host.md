# Phase 1: Host audit and hardening

Goal: turn the existing Proxmox install into a clean, secured, reproducible host before any VM is created.
Each step ends with a **checkpoint**. Do not move on until it passes. Record each checkpoint in `docs/journal.md`.

**How to use this guide.** Every step has a *Why* (the reasoning), a *Threat* (what goes wrong if you skip it) and a *Think* question. Before running the commands, answer the *Think* question in your journal in your own words. Then do the step, verify it, and if you can, break it on purpose and watch what fails.

## 1. Audit results (2026-10-13)

| Item | Found | Verdict |
|---|---|---|
| Version | `pve-manager/9.2.2`, kernel `7.0.2-6-pve` | OK |
| Hostname | `pve1.home.arpa` | OK, matches the design |
| Network | `vmbr0` static `192.168.8.10/24` on `nic1`, gateway `192.168.8.1`; `nic0` unused (DOWN) | OK, but **.10 is inside the router's DHCP pool** (fix in step 2) |
| Disk | One 465.8 GB NVMe: 1 GB EFI, LVM with 8 GB swap, 96 GB `root` (ext4, storage `local`), 337.9 GB thin pool (`local-lvm`) | OK, matches ADR-007. No room for local backups beyond ~90 GB on `local` |
| RAM | 31 GB usable, 8 GB swap | OK |
| CPU virtualization | `svm` flag on all 16 threads | OK (SVM enabled in BIOS) |
| IOMMU | AMD-Vi active, IOMMU groups created | OK; GPU group still to check (step 7) |
| Repositories | `pve-enterprise.sources`, `ceph.sources`, `debian.sources`; no `pve-no-subscription` | **To fix**: without a subscription, `apt update` fails on the enterprise repos (step 3) |
| Firewall | Not configured yet | The repo's `host/cluster.fw` **must not be used as is** at home: its management set is the VPN range `10.99.0.0/24`, so enabling it would lock you out. Use `host/cluster.home.fw` (step 6) |

## 2. Make the host IP permanent

> **Why**: every other component (Terraform endpoint, firewall rules, your SSH config, the workstation route to 10.20.0.0/16) points at `192.168.8.10`. Infrastructure needs stable identifiers.
> **Threat**: if the router gives .10 to a phone, you get an IP conflict: the host becomes intermittently unreachable, and traffic meant for it may reach another device.
> **Think**: why is a DHCP reservation often preferred over a static address outside the pool in real companies?

The router's DHCP pool covers `.1`–`.249`, so it could hand `192.168.8.10` to another device.

1. On the host, read the bridge's MAC address: `ip -br link show vmbr0` (expected `d8:43:ae:4f:6e:8b`, derived from the IPv6 link-local address).
2. In the GL.iNet admin page (`http://192.168.8.1`), go to **Network > LAN > Address Reservation** and reserve `192.168.8.10` for that MAC.

Alternative: shrink the DHCP pool to `.100`–`.249` in the same page, which also leaves `.2`–`.99` for fixed addresses.

**Checkpoint**: the reservation (or new pool) is visible in the router; `ping 192.168.8.10` works from the workstation.

## 3. Save the current config, then fix the repositories

> **Why**: an unpatched hypervisor is the single most valuable target in the lab: compromise it and every VM is compromised. Patching needs a working update source. The tarball first is a habit: *always have a way back before a change*.
> **Threat**: enterprise repos without a subscription return 401, so `apt` silently never installs security fixes.
> **Think**: what is the difference between the enterprise and no-subscription repos, and why is no-subscription acceptable for a lab but debatable in production?

Keep a monitor and keyboard plugged into the PC for this whole phase (the July lesson: always have a local console before touching network or kernel).

```bash
# Snapshot of the config before any change
tar czf /root/pve-config-before-phase1-$(date +%F).tar.gz /etc/pve /etc/network/interfaces /etc/apt

# Disable the enterprise repositories (they need a paid subscription)
for f in /etc/apt/sources.list.d/pve-enterprise.sources /etc/apt/sources.list.d/ceph.sources; do
  grep -q '^Enabled:' "$f" || echo 'Enabled: no' >> "$f"
done

# Add the free no-subscription repository (Debian 13 "trixie")
cat > /etc/apt/sources.list.d/proxmox.sources <<'EOF'
Types: deb
URIs: http://download.proxmox.com/debian/pve
Suites: trixie
Components: pve-no-subscription
Signed-By: /usr/share/keyrings/proxmox-archive-keyring.gpg
EOF

apt update && apt full-upgrade -y
```

If `apt full-upgrade` installs a new kernel, reboot from the local console and check the host comes back on `192.168.8.10`.

**Checkpoint**: `apt update` shows no error (no `401 Unauthorized`); `pveversion` prints the upgraded version.

## 4. Named admin account with two-factor authentication

> **Why**: *accountability* and *least privilege*. A named account means every action in the logs maps to a person; `root` is shared and anonymous. 2FA means a stolen password alone is not enough. The `lab` pool lets later API tokens be scoped to lab VMs only instead of the whole host.
> **Threat**: one leaked root password gives full, untraceable control of every VM.
> **Think**: why keep `root@pam` at all, and why does it still need 2FA?

Replace `<you>` with your username.

```bash
apt install -y sudo
adduser <you>
usermod -aG sudo <you>
pveum user add <you>@pam --comment "Lab administrator"
pveum acl modify / --users <you>@pam --roles Administrator
pveum pool add lab --comment "Private cloud lab"
```

Then in the web UI: log in as `<you>` (realm *Linux PAM*), open **your username (top right) > TFA > Add > TOTP**, scan it with your authenticator app. Do the same for `root@pam`, and store the root password in your password manager: it remains the emergency account.

**Checkpoint**: web login as `<you>@pam` asks for a TOTP code; `pveum pool list` shows `lab`.

## 5. SSH with a key only

> **Why**: reduce the *attack surface*. Passwords can be guessed or reused; a private key never leaves your workstation. Forbidding root login forces the named account (step 4) plus `sudo`, which is logged.
> **Threat**: password SSH is the first thing automated scanners brute-force.
> **Think**: why must the old SSH session stay open while you test the new config? What is the general rule behind it?

From the workstation (key `lab_admin` from Phase 0):

```bash
ssh-copy-id -i ~/.ssh/lab_admin.pub <you>@192.168.8.10
ssh -i ~/.ssh/lab_admin <you>@192.168.8.10   # must work without a password
```

Then on the host, **keeping that SSH session open** until the test passes:

```bash
cat > /etc/ssh/sshd_config.d/10-hardening.conf <<'EOF'
PermitRootLogin no
PasswordAuthentication no
KbdInteractiveAuthentication no
EOF
sshd -t && systemctl reload ssh
```

**Tell SSH which key to use.** SSH only tries your default key (`~/.ssh/id_ed25519`) unless told otherwise. If you have several keys, a plain `ssh <you>@192.168.8.10` offers the wrong one and fails with `Permission denied (publickey)`, even though the right key is installed. Add this block to the **end** of `~/.ssh/config` on the workstation (do not overwrite the file):

```
Host pve1
  HostName 192.168.8.10
  User <you>
  IdentityFile ~/.ssh/lab_admin
  IdentitiesOnly yes
```

Then `ssh pve1` works. The host's log (`journalctl -u ssh -n 15 --no-pager`) shows `Accepted publickey` on success and `Connection closed by authenticating user <you> [preauth]` when the client gave up because none of its keys was accepted.

**Checkpoint**, from a new terminal on the workstation: `ssh pve1` works with the key; `ssh root@192.168.8.10` is refused.

## 6. Datacenter firewall (home variant)

> **Why**: *default deny*. Instead of listing what to block (impossible to complete), you list what to allow and drop everything else. Management ports (22, 8006) are only reachable from the admin network.
> **Threat**: without it, every device on the flat's network (and any malware on them) can reach the Proxmox login page and SSH.
> **Think**: why is `policy_out` ACCEPT and not DROP here? What would you gain and lose by changing it?

Copy the home variant of the firewall to the host. It differs from `host/cluster.fw` only in its admin network: `192.168.8.0/24` (home LAN) instead of the VPN `10.99.0.0/24`, and it drops the WireGuard and ACME rules that only apply to a public server.

```bash
# from the workstation
scp host/cluster.home.fw <you>@192.168.8.10:/tmp/cluster.fw
# on the host
sudo cp /tmp/cluster.fw /etc/pve/firewall/cluster.fw
sudo pve-firewall compile >/dev/null && sudo pve-firewall status
```

If you lose access, from the local console: `pve-firewall stop`, fix the file, then `pve-firewall start`.

**Checkpoint**: `pve-firewall status` says `enabled/running`; the web UI and SSH still work from the workstation; from another device on the LAN that is not in the admin network (if you narrow it later), port 8006 is closed.

## 7. Check the GPU's IOMMU group (for the LLM module, no change yet)

> **Why**: *gather facts before designing*. Passthrough only works cleanly if the GPU is isolated in its own IOMMU group; knowing this now avoids redesigning later.
> **Threat**: devices sharing a group must be passed through together, and a VM with direct device access can reach memory it should not (the IOMMU is the isolation boundary).
> **Think**: from a security point of view, what does the IOMMU protect the host from?

```bash
for d in /sys/kernel/iommu_groups/*/devices/*; do
  g=${d#*/iommu_groups/}; echo "group ${g%%/*}: $(lspci -nns ${d##*/})"
done | sort -V | grep -i -A1 -B1 nvidia
```

Good result: the RTX 4060 VGA and its audio function sit alone in their group. If other devices share it, note them; passthrough will need extra work in Phase 8.

**Checkpoint**: output pasted into the journal.

## 8. Phase 1 exit criteria

Verified 2026-11-28 (see the journal entry of that date).

- [x] Host IP reserved on the router
- [x] Repositories fixed, system up to date
- [x] Named admin account with TOTP; root has TOTP too
- [x] `lab` pool created
- [x] SSH by key only, root SSH refused
- [x] Datacenter firewall enabled with the home admin network
- [x] GPU IOMMU group recorded
- [x] Journal entry written
- [x] Memory test passed after the RAM upgrade (added 2026-11-28). First run failed at 3200 MT/s; one faulty stick found and removed, full pass on 2026-12-10 with 3 x 16 GB at 3200 MT/s. See the [RAM postmortem](postmortem-ram.md)
