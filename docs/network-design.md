# Network design: choices and reasons

Status: the host firewall (`host/cluster.home.fw`, Phase 1) and the SDN zone with its five VNets (`host/sdn-lab.sh`, Phase 2) are **deployed and tested** (2026-11-28, see the [journal](journal.md)). The `vk8s` VNet and the VMs are still planned. Claims still marked *(verify)* have not been tested yet.

Diagrams: [current host state and target lab network](diagrams.md).

## 1. Layers at a glance

```
Internet
  └─ colocation box (not ours, no port forwarding)
       └─ Wi-Fi ─ Beryl AX (192.168.8.1, repeater mode, our private LAN 192.168.8.0/24)
            ├─ cable ─ pve1 (vmbr0 = 192.168.8.10, bridge on nic1)
            │            └─ SDN zone "lab" (routed + NATed by the host)
            │                 ├─ vpub  10.20.0.0/24  proxy, honeypot
            │                 ├─ vapp  10.20.1.0/24  API, client VMs
            │                 ├─ vdata 10.20.2.0/24  object storage
            │                 ├─ vops  10.20.3.0/24  CI runner, monitoring, SIEM
            │                 └─ vllm  10.20.4.0/24  LLM + GPU
            └─ Wi-Fi ─ your workstation (DHCP, plus a static route to 10.20.0.0/16 via .10)
```

## 2. Decisions

| # | Decision | Why | Alternative rejected | Cost / risk |
|---|---|---|---|---|
| N1 | Own router (Beryl AX) in repeater mode between us and the box | We do not control the box (shared flat). The router gives us a private LAN we fully manage, isolated from housemates | Plug the PC straight into the box | Double NAT; one more device to harden; one usable LAN port |
| N2 | Host on a fixed IP inside our LAN (`.10`, to be reserved on the router) | Everything points at it (Terraform, SSH, firewall) | DHCP without reservation | Needs a reservation or an address outside the DHCP pool |
| N3 | Proxmox SDN, zone type `simple` | One node only: no need for VXLAN/EVPN. Each VNet is a separate Linux bridge, so it is a separate Layer-2 broadcast domain | VXLAN, EVPN, hand-written bridges | Cannot span several nodes later without changing zone type |
| N4 | **Five VNets**, one per trust level (public, app, data, ops, llm) | Segmentation limits blast radius: a compromised public proxy or honeypot should not see the database/storage network | One flat network | More rules to write and test |
| N5 | `/24` per VNet, gateway `.1` on the host, fixed IPs `.10`–`.20` for infrastructure, DHCP `.100`–`.200` for client VMs | Easy to read an IP and know the zone; infra addresses never collide with DHCP | One big `/16` | None significant |
| N6 | SNAT on every subnet | VMs reach the Internet (updates, GitLab) through the host with no extra router config | Real routing with routes on the Beryl | VMs are not reachable *from* the LAN by their real address; logs show the host IP *(verify)* |
| N7 | dnsmasq DHCP + `pve` IPAM | Built in to SDN, no extra VM; IPAM keeps leases consistent with Proxmox | A separate DHCP server | Zone must declare `--ipam pve` (known pitfall) |
| N8 | Datacenter firewall: default **DROP inbound**, per-VM security groups (`sg-*`) attached by Terraform | Deny by default; a rule is added only for a service that needs it, and it lives in Git | Allow-all, host-level iptables by hand | Locks you out if the admin network is wrong (hence `cluster.home.fw`) |
| N9 | Admin network = the home LAN `192.168.8.0/24` (home variant), not the VPN `10.99.0.0/24` | There is no public IP and no inbound VPN (ADR-008); the repo's original file assumed a rented server | Reuse `cluster.fw` | LAN is wider than a single admin PC; tighten to your workstation's IP later |
| N10 | Workstation reaches VMs with a static route `10.20.0.0/16 via 192.168.8.10` | Simple, no proxy/jump host for SSH | SSH jump host, port forwards | Route must be set on each workstation; Beryl does not know it *(verify)* |
| N11 | Remote access only by outbound connections (Tailscale, KVM) | No port can be opened on the box | Port forward + WireGuard | Depends on a third-party service |
| N12 | Honeypot never exposed on the colocation connection | Attackers would target the shared flat's Internet line | Expose port 2222 | Honeypot sees only internal/test traffic |

## 3. How a request flows

1. Your laptop (192.168.8.x) wants `api-01` (10.20.1.10). It has no direct path, so it sends the packet to the host (`192.168.8.10`) because of the static route.
2. The host routes it into the `vapp` bridge. Before it reaches the VM, the Proxmox firewall applies the VM's groups (`sg-admin` allows SSH from 192.168.8.0/24; `sg-api` allows 8080 only from `proxy-01`).
3. The reply goes back through the host to the laptop.
4. When a VM calls GitLab, it goes out through its subnet gateway (`.1` on the host), the host rewrites the source address (SNAT), the Beryl rewrites it again, and the box rewrites it a third time.

## 4. Things I am not certain about *(verify in Phase 2)*

- Does the Beryl's DNS resolve `pve1.home.arpa`? If not, add a local DNS record on the router or use `/etc/hosts` on the workstation.
- ~~Does SNAT on `vapp` also rewrite traffic going to `192.168.8.0/24`?~~ **Answered in Phase 2:** the laptop reaches a container through the static route and the replies come back normally, and the container sees the laptop's real address (which is what lets `sg-admin` match it). SNAT only rewrites new connections that a VM starts towards the outside.
- ~~Is VNet-to-VNet traffic really blocked?~~ **Answered in Phase 2:** no, not by itself. Without a guest firewall, `vapp` reached `vdata` freely; with the guest firewall on (`policy_in: DROP` + `sg-admin`), ping was dropped and `nmap` showed every port `filtered`. Isolation comes from the firewall, not from the VNets. Side finding: the host answers `Destination Host Unreachable` for empty addresses but stays silent for firewalled hosts, so a scanner on another VNet can tell which addresses are in use. Accepted for now; revisit in the security phases.
- Does the Wi-Fi repeater link throttle admin traffic or restart often? A wired connection to the box would remove this unknown if it becomes a problem.

## 5. Phase 2 checks (summary)

- Test VM on each VNet: gets a DHCP lease in `.100`–`.200`, reaches the Internet, **cannot** reach the other VNets except through allowed rules.
- Workstation can SSH to a test VM through the static route.
- `nmap` matrix recorded in the journal.
