# Lab journal

One entry per working session: what was done, what was observed (command and useful output), problems with their cause and fix, and the next action.

## YYYY-MM-DD — <step>
- Done:
- Observed (command and useful output):
- Problem / cause / fix:
- Next action:

## 2026-10-13 — Phase 1: host audit
- Done: audited the existing Proxmox install.
- Observed: `pve-manager/9.2.2` (kernel 7.0.2-6-pve), `pve1.home.arpa`, `vmbr0` 192.168.8.10/24 on `nic1`, one 465.8 GB NVMe (96 GB root, 338 GB thin pool), 31 GB RAM, SVM on, AMD-Vi IOMMU on. Only enterprise repositories configured.
- Problem / cause / fix: host IP inside the router DHCP pool (.1–.249), so reserve it; enterprise repos without subscription, so switch to no-subscription; repo `cluster.fw` uses the VPN admin range, so use `host/cluster.home.fw` at home.
- Next action: work through `docs/phase-1-host.md`.

## 2026-10-20 — Phase 1: GPU IOMMU group (step 7)
- Done: listed IOMMU groups for the GPU.
- Observed: group 16 holds only the RTX 4060 (`2b:00.0` VGA `10de:2882`) and its HDMI audio function (`2b:00.1` `10de:22be`). Nothing else shares the group. Group 15: Realtek RTL8125 2.5GbE NIC alone. Group 17: AMD dummy function alone.
- Conclusion: the GPU is cleanly isolated, so passthrough (LLM module) needs no ACS override. No change made now.
- Also confirmed: key-only SSH works for `ahmed@pve1`.
- Next action: confirm `pve-firewall status` (step 6), then Phase 1 exit list, then Phase 2.

## 2026-10-20 — Phase 1: datacenter firewall (step 6)
- Done: installed `cluster.home.fw` as the datacenter firewall.
- Observed: `pve-firewall status` → `Status: enabled/running`.
- Next action: confirm web UI and SSH still work in a new session, tick the Phase 1 exit list, start Phase 2.

## 2026-11-28 — Phase 1: exit-checklist verification (after BIOS update and RAM upgrade)
- Done: re-ran every Phase 1 check as root.
- Observed:
  - `pve-manager/9.2.21`, kernel `7.0.14-25-pve`. Repos: `pve-enterprise` and `ceph` set to `Enabled: no`; `pve-no-subscription` and Debian security active. `apt update` clean, but **112 packages upgradable**.
  - Users `ahmed@pam` and `root@pam` enabled; ACL `/ Administrator ahmed@pam`; pool `lab` exists.
  - `sshd -T`: `permitrootlogin no`, `passwordauthentication no`, `kbdinteractiveauthentication no`.
  - `pve-firewall status`: `enabled/running`.
  - `vmbr0` 192.168.8.10/24, MAC `d8:43:ae:4f:6e:8b`. RAM 4 x 16 GB at 3200 MT/s (62 GiB usable). EFI boot order: proxmox (0004) first.
  - Phase 2 pre-checks: `net.ipv4.ip_forward = 1`; no SDN zone yet.
- Problem / cause / fix: first run done as `ahmed` failed with `command not found`, because `/usr/sbin` is not in a normal user's PATH; re-ran after `sudo -i`.
- Then: `apt full-upgrade` installed the 112 updates (incl. systemd, libc, shim-signed). `pveum user tfa list` shows a TOTP entry for both `ahmed@pam` and `root@pam`. Note: 2FA lives in `/etc/pve/priv/tfa.cfg`, so `pveum user list` does not show it.
- Note: Debian 13 has no rsyslog by default, so there is no `/var/log/auth.log`; sudo records are read with `journalctl _COMM=sudo`.
- After reboot: `pve-manager/9.3.1`, running kernel `7.0.14-30-pve`, 0 packages upgradable, firewall `enabled/running` on its own at boot.
- Router: reservation of 192.168.8.10 for `d8:43:ae:4f:6e:8b` confirmed in the GL.iNet admin page.
- Result: Phase 1 exit list complete. Only open item: memory test after the RAM upgrade.
