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
- Problem / cause / fix: host IP inside the router DHCP pool (.1–.249), so reserve it. Enterprise repos without subscription, so switch to no-subscription. Repo `cluster.fw` uses the VPN admin range, so use `host/cluster.home.fw` at home.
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
  - `pve-manager/9.2.21`, kernel `7.0.14-25-pve`. Repos: `pve-enterprise` and `ceph` set to `Enabled: no`. `pve-no-subscription` and Debian security active. `apt update` clean, but **112 packages upgradable**.
  - Users `ahmed@pam` and `root@pam` enabled. ACL `/ Administrator ahmed@pam`. Pool `lab` exists.
  - `sshd -T`: `permitrootlogin no`, `passwordauthentication no`, `kbdinteractiveauthentication no`.
  - `pve-firewall status`: `enabled/running`.
  - `vmbr0` 192.168.8.10/24, MAC `d8:43:ae:4f:6e:8b`. RAM 4 x 16 GB at 3200 MT/s (62 GiB usable). EFI boot order: proxmox (0004) first.
  - Phase 2 pre-checks: `net.ipv4.ip_forward = 1`. No SDN zone yet.
- Problem / cause / fix: first run done as `ahmed` failed with `command not found`, because `/usr/sbin` is not in a normal user's PATH. Re-ran after `sudo -i`.
- Then: `apt full-upgrade` installed the 112 updates (incl. systemd, libc, shim-signed). `pveum user tfa list` shows a TOTP entry for both `ahmed@pam` and `root@pam`. Note: 2FA lives in `/etc/pve/priv/tfa.cfg`, so `pveum user list` does not show it.
- Note: Debian 13 has no rsyslog by default, so there is no `/var/log/auth.log`. Sudo records are read with `journalctl _COMM=sudo`.
- After reboot: `pve-manager/9.3.1`, running kernel `7.0.14-30-pve`, 0 packages upgradable, firewall `enabled/running` on its own at boot.
- Router: reservation of 192.168.8.10 for `d8:43:ae:4f:6e:8b` confirmed in the GL.iNet admin page.
- Result: Phase 1 exit list complete. Only open item: memory test after the RAM upgrade.

## 2026-11-28 — Phase 2: SDN zone and five VNets (steps 1–2)
- Done: ran `host/sdn-lab.sh` as root.
- Observed: `net.ipv4.ip_forward = 1` already. `apt install dnsmasq` created the boot link `multi-user.target.wants/dnsmasq.service`, then `systemctl disable --now dnsmasq` removed it. `SDN applied. Interfaces present: vapp vdata vllm vops vpub`. Gateways `10.20.0.1`–`10.20.4.1/24` present, state `UNKNOWN` (bridges with no ports yet, normal). Only `dnsmasq@lab.service` running. The global `dnsmasq.service` is not.
- Lesson: the VNets need their own DHCP server because DHCP is a broadcast and never crosses the host, so the Beryl cannot serve them. The default global dnsmasq must be off or it would answer on `vmbr0` as a rogue DHCP server. (Blog post candidate.)
- Next action: step 3, laptop route to 10.20.0.0/16.

## 2026-11-28 — Phase 2: laptop route (step 3)
- Done: `nmcli connection modify "FB5" +ipv4.routes "10.20.0.0/16 192.168.8.10"` on the laptop (Linux, Wi-Fi profile FB5).
- Problem / cause / fix: `ping 10.20.1.1` gave 100% loss. `ip route get 10.20.1.1` showed `via 192.168.8.1`: `nmcli modify` only saves the profile, it does not apply it. Fixed with `nmcli connection up "FB5"`. Route then `via 192.168.8.10` (longest prefix match beats the default route).
- Observed: `ping -c3 10.20.1.1` 3/3 replies, ~2.8 ms (Wi-Fi to the Beryl, then cable to pve1).
- Next action: step 4, test containers on vapp and vdata.

## 2026-11-28 — Phase 2: test containers (step 4)
- Done: downloaded `debian-13-standard_13.6-1_amd64.tar.zst`. Created unprivileged LXC 9901 `t-app` on `vapp` and 9902 `t-data` on `vdata` (pool `lab`, 256 MB, 2 GB, DHCP, `firewall=1`).
- Observed: t-app `10.20.1.100/24`, t-data `10.20.2.100/24` (first address of each DHCP range, served by `dnsmasq@lab`). From t-app: `ping 1.1.1.1` OK (ttl 50, ~11 ms), `ping deb.debian.org` OK (resolves to Fastly 151.101.66.132): routing, SNAT and DNS work.
- Warning: `Systemd 257 detected. You may need to enable nesting.` Harmless for these tests. Real containers would need `--features nesting=1` (tradeoff: more of /proc and /sys exposed to the container).
- Next action: step 5, isolation test without container firewalls.

## 2026-11-28 — Phase 2: baseline isolation test (step 5)
- Done: pinged t-data (`10.20.2.100`) with no container firewall enabled.
- Observed: from t-app `ttl=63`, 0.07 ms, 2/2. From laptop `ttl=63`, 2–4 ms, 2/2. Both work.
- Why: VNets are separate Layer-2 segments, but pve1 routes between them (`ip_forward = 1`). The datacenter `policy_in: DROP` protects pve1's own services (traffic *to* the host), not traffic the host *forwards* to guests. Guests are only filtered once their own firewall is enabled. Lesson: separate networks are not isolation. Firewall rules are. TTL 63 = exactly one routing hop (pve1).
- Answers a network-design.md open question: laptop -> VM works through the static route and the reply is not broken by SNAT (SNAT only rewrites new outgoing connections. Replies follow conntrack).
- Next action: step 6, enable the firewall on t-data.

## 2026-11-28 — Phase 2: firewall on t-data (step 6)
- Done: created `/etc/pve/firewall/9902.fw` (`enable: 1`, `policy_in: DROP`, `GROUP sg-admin`).
- Observed: t-app -> t-data ping 0/2 (dropped). Laptop -> t-data ping 2/2 (`sg-admin` allows ICMP from 192.168.8.0/24). `nmap -Pn -p 22,80,443,3900,8080` from t-app: all `filtered`.
- Why: the firewall matches packet fields, not "who is on the LAN": source 192.168.8.207 matches `-source 192.168.8.0/24`, source 10.20.1.100 matches nothing, so `policy_in: DROP` applies. Works only because inbound traffic from the laptop is not NATed.
- Note: `Host is up.` in nmap is not evidence: `-Pn` tells nmap to assume it.
- Finding (information leak, blog post candidate): from t-app, `ping -c6 10.20.2.150` (empty address) returns `From 10.20.1.1 Destination Host Unreachable`, while t-data (filtered) stays silent. pve1 answers ARP-failure with ICMP unreachable. T-data answers pve1's ARP (Layer 2, not filtered by the IP firewall), so no error is sent. A scanner on another VNet can therefore enumerate live hosts: silence = alive, unreachable = empty. A first test with `-c2 -W2` was too short to see it (ARP gives up after ~3 s). Accepted for now (attacker must already be inside a VNet). Possible fixes for the DevSecOps phase: host OUT rule dropping ICMP host-unreachable towards the VNets, or a VNet-level forward firewall.

| From -> to | Before firewall | After firewall | Expected after |
|---|---|---|---|
| t-app -> t-data (ping) | allowed | blocked | blocked |
| laptop -> t-data (ping) | allowed | allowed | allowed |
| t-app -> t-data (nmap 22,80,443,3900,8080) | not tested | filtered | filtered |
| t-app -> Internet (ping 1.1.1.1) | allowed | allowed | allowed |

- Next action: step 7, clean up the test containers.

## 2026-11-28 — Phase 2: clean up (step 7) and exit
- Done: stopped and destroyed 9901 and 9902 (`vm-9901-disk-0`, `vm-9902-disk-0` removed from local-lvm), removed `9902.fw`. `pct list` empty. Debian 13 template kept in `local`.
- Result: Phase 2 exit list complete. Open item carried forward: ICMP host-unreachable leak (see step 6 entry), to revisit in the DevSecOps phases.
- Next action: memtest when the PC can be left alone. Then Phase 2b (remote access).

## 2026-11-28 — Phase 1 follow-up: memory test after the RAM upgrade
- Done: booted Memtest86+ v7.20 on pve1 with the 4 x 16 GB kit running at 3200 MT/s (XMP/DOCP profile on).
- Observed: **failed** in pass 0, test #8, with 91,281 errors, all clustered around the 46.1 GB address.
- Why it matters: RAM that returns wrong bits corrupts data silently (VM disks, ZFS/LVM metadata, the Proxmox cluster database). That is why the Phase 1 exit list says the memory test must pass before any VM stores real data.
- Reading the result: errors grouped in one address range point to a single stick (or rank), or to the kit being unstable at its XMP speed with four sticks, rather than random noise across all memory. The address alone does not say which slot is at fault, because the memory controller interleaves addresses across both channels and ranks.
- Plan: (1) retest with XMP/DOCP off (JEDEC default speed). If it passes, the problem is the overclock, not a stick, and the fix is a lower speed or looser timings. (2) If it still fails, test each stick alone in the same slot to find the faulty one and replace it under warranty.
- Status: Phase 1 exit item "Memory test passed" stays open. Phases 1 and 2 remain usable for test containers that hold no real data.
- Next action: JEDEC retest when the PC can be left alone for a few hours.

## 2026-12-10 — Phase 1 follow-up: memory fault found and fixed
- Done: retested with XMP/DOCP off (DDR4-2133), then tested each stick alone in slot A2, then the final 3-stick layout at default speed, 3600 MT/s and 3200 MT/s.
- Observed: at 2133 the test still failed (test #3, same 46.1 GB address), so the overclock was not the cause. Alone in A2, both Corsair sticks and one HyperX stick pass. The other HyperX stick fails. With the three good sticks (HyperX in A1, Corsair in A2 and B2, B1 empty, 48 GB): full Memtest86+ pass at default speed. 3600 MT/s does not train. Full pass at 3200 MT/s (XMP).
- Problem / cause / fix: one faulty HyperX stick. Removed it. The host runs 3 x 16 GB = 48 GB at 3200 MT/s. Full write-up: [RAM postmortem](postmortem-ram.md).
- Status: Phase 1 exit item "Memory test passed" closed.
- Next action: re-enable Secure Boot, check the EFI boot order, warranty claim for the bad stick. Then Phase 2b (remote access).

## 2026-12-10 — Phase 2b: remote access with Tailscale
- Done: Tailscale account (login with 2FA), device approval on, access policy saved **before** the host joined (`host/tailscale-policy.hujson`, `grants` syntax). Laptop (Arch) joined and was held as "Needs approval" until approved. Host installed from the signed apt repository (`tailscale 1.106.4`, plus `tailscale-archive-keyring`). `tailscale up --advertise-tags=tag:lab --advertise-routes=10.20.0.0/16 --snat-subnet-routes=false --accept-dns=false`. Laptop's Tailscale address added to the `management` IP set, an ICMP host rule and `sg-admin`. `pve-firewall compile` OK.
- Observed: admin console shows `pve1` with `tag:lab`, "Expiry disabled", "Subnets". Its endpoints include the five VNet gateways `10.20.0-4.1`. From a phone hotspot: `tailscale ping pve1` answers `via DERP(par)` in 52 to 191 ms. SSH and the web UI work over the host's Tailscale address.
- Problem / cause / fix: (1) `tailscale up` warned about IPv6 forwarding and UDP GRO. Both left as is (IPv4-only route. GRO is a throughput tweak). (2) The hotspot connection was relayed, not direct: the carrier's NAT (CGNAT) blocks hole punching. Traffic stays end-to-end encrypted, only latency suffers. (3) `ssh ahmed@pve1` hung silently: the `Host pve1` alias in `~/.ssh/config` points at 192.168.8.10, unreachable from the hotspot, and kitty's `kitten ssh` alias hid the error. `ssh` to the Tailscale IP then failed with `Permission denied (publickey)` because no Host block matched, so the lab key was not offered. Fix: a second alias `pve1-ts` with the Tailscale IP and the same key, keeping `pve1` as the LAN fallback.
- Negative tests (from the laptop, over the hotspot): `nc -zv -w 5 <pve1 TS IP> 111` and `... 3128` both time out. 111 is blocked by both layers. 3128 is allowed by the Proxmox `management` set, so its timeout shows the Tailscale policy works on its own. Mistake worth noting: the first 111 test was run inside the SSH session on pve1 and showed `open`, because a host connecting to its own address never goes through the tunnel.
- Next action: Phase 3 (images and bootstrap). Optional: negative test from the phone (Proxmox firewall layer alone). LAN control test `nc -zv 192.168.8.10 3128`.


## 2026-12-11 — Phase 3: first template (Debian 13) built and tested
- Done: downloaded `debian-13-genericcloud-amd64.qcow2` (328 MB) and `SHA512SUMS`. `sha512sum --check --ignore-missing` → `OK`. Installed `libguestfs-tools` on the host. `virt-customize` added `qemu-guest-agent` to a copy of the image and truncated `/etc/machine-id`. Created VM 9001 (`x86-64-v2-AES`, virtio, `vapp` with firewall flag, serial console), imported the disk into `local-lvm`, added the cloud-init drive, `qm template 9001`.
- Observed: disk renamed `base-9001-disk-0` (3 GB virtual size). Linked test clone 9101 with `ciuser ops`, the admin key and DHCP: agent answered, IP `10.20.1.101`, SSH with the lab key worked, hostname `test-debian`, root disk grown to 9.7 GB, guest agent active, passwordless sudo OK. Test clone destroyed afterwards.
- Problem / cause / fix: `cloud-init status --long` showed `degraded done`. Cause: deprecation warning for the `user:` key in the user data Proxmox generates, `errors: []`. No fix needed now. A custom snippet with `users:` would remove it.
- Next action: monitoring VM (`mon-01`) from this template. Then script the other three templates and the Terraform tokens.

## 2026-12-11 — AIOps 1: monitoring VM mon-01
- Done: full clone of template 9001 as VM 311 `mon-01` on `vops` (10.20.3.11/24, 2 cores, 4 GB, 40 GB, starts at boot). Docker CE from the signed official repository. Then, one service at a time, each file written and validated by hand: Prometheus + node-exporter, Grafana (data sources provisioned, dashboard 1860), Loki, Alloy, Alertmanager to Discord. Guide: [aiops-1-monitoring.md](aiops-1-monitoring.md). Decision: [ADR-011](adr/011-monitoring-vm-before-kubernetes.md).
- Observed: `hello-world` OK. Prometheus targets `prometheus`, `node`, `alertmanager` all UP. Grafana Loki data source test: "Data source successfully connected". Alloy UI: six components Healthy. `loki/api/v1/label/job/values` → `["docker","systemd-journal"]`. `promtool check config` SUCCESS (3 rules). `amtool check-config` SUCCESS.
- Incident drill 1: stopped node-exporter. `TargetDown` pending, then firing after 2 minutes. Discord `[FIRING:1]` at 18:37, `[RESOLVED]` at 18:42 after restarting it (5 minutes = `group_interval`).
- Problem / cause / fix: (1) Docker's repository written over `debian.sources`, so Debian packages disappeared. Moved to `docker.sources`, `debian.sources` rewritten. (2) Grafana restart loop "data source not found": first start without `apiVersion: 1` stored the data source without its fixed uid. A one-off `deleteDatasources` block fixed it. (3) YAML indentation put `alloy` inside the `loki` service. (4) Edited the container-side path `/etc/prometheus/...` on the VM instead of `/opt/monitoring/prometheus/...`. (5) Alert "Source" links pointed at the container ID until `--web.external-url` was set. (6) `&` instead of `&&` made the `VALID` check meaningless.
- Lesson: alert latency is a chain (scrape interval, rule evaluation, `for`, `group_wait`, `group_interval`). The 5-minute gap between firing and resolved is configuration, not a bug. (Blog post candidate.)
- Next action: restrict mon-01's ports with `sg-mon`, then instrument domain-finder and run it in the lab.

## 2026-12-12 — AIOps 1: mon-01 firewall and the Tailscale bypass
- Done: corrected `sg-mon` (3100 from the lab only, web UIs 3000/9090/9093/12345 from the LAN and the laptop), added the laptop's Tailscale address to `sg-admin`, enabled the VM firewall with `/etc/pve/firewall/311.fw` (`policy_in: DROP`, groups `sg-admin` and `sg-mon`). Guide: [aiops-1-monitoring.md, step 8](aiops-1-monitoring.md#8-restrict-mon-01s-ports-with-the-proxmox-firewall).
- Observed: from pve1 (source `10.20.3.1`), 3100 open, 3000/9090/9093/12345 time out. From the laptop, everything was open, **including 3100**.
- Problem / cause / fix: `ip route get 10.20.3.11` on the laptop showed `dev tailscale0` even at home. `tcpdump` on mon-01 showed the laptop's real Tailscale address, so no NAT. `iptables -S FORWARD` on pve1: `-j ts-forward` before `-j PVEFW-FORWARD`, and `ts-forward` accepts every packet marked as coming from `tailscale0`. `ts-input` also had `-i tailscale0 -j ACCEPT`. So all Tailscale traffic skipped the Proxmox firewall, for the host and every VM. Fix: `tailscale set --netfilter-mode=off`.
- After the fix: laptop gets the 4 UIs and a timeout on 3100. `ssh pve1-ts hostname` → `pve1`. Proxmox web UI loads over Tailscale. Phase 2b negative tests rerun: 111 and 3128 on the host's Tailscale address time out.
- Lessons: (1) test a firewall from the machine the rule is about. Two first attempts ran on mon-01 itself and on pve1. (2) Correct rules prove nothing until a negative test passes from the real path. (3) The 2026-12-10 claim "111 blocked by both layers" was wrong, only the Tailscale policy blocked it. The Phase 2b guide is corrected. (Blog post candidate: "my firewall rules were right and still did not apply".)
- Next action: instrument domain-finder (structured logs, metrics, dead man's switch) and run it in the lab.
