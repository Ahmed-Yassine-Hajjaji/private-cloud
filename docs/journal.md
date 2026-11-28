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
