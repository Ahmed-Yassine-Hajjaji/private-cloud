# Phase 2: Virtual networks and isolation

Goal: create the five lab networks on the host, reach them from your laptop, and **prove** with tests which traffic is allowed between them.
Same format as Phase 1: each step has a *Why*, a *Threat* and a *Think* question. Answer the *Think* question in your journal before running the step. Record each checkpoint in `docs/journal.md`.

Reasoning behind the design: [network-design.md](network-design.md). Firewall details: [firewall-explained.md](firewall-explained.md).

## 0. Before you start

Phase 1 must be finished. Check the exit list at the end of [phase-1-host.md](phase-1-host.md), especially:

```bash
pve-firewall status          # expected: Status: enabled/running
pveum pool list              # expected: lab
apt update                   # expected: no error
```

Keep the monitor and keyboard plugged in: this phase changes networking on the host.

> **Scope change**: internal DNS for `lab.ahmedyassinehajjaji.dev` moves to Phase 3. It needs a VM to run on (Unbound on `proxy-01`), and no lab service needs a name before then. Running a DNS server on the hypervisor itself would add attack surface for no gain.

## 1. Check that the host can route

> **Why**: the host is the router between the five lab networks and your LAN. Linux only forwards packets between interfaces if IP forwarding is on.
> **Threat**: with forwarding off, VMs get an address but cannot reach anything, which looks like a firewall or DHCP problem and wastes hours.
> **Think**: a router and a firewall are both "boxes that pass packets". What is the difference in what each one decides?

```mermaid
flowchart LR
  laptop["Laptop<br/>192.168.8.207<br/>route: 10.20.0.0/16 via 192.168.8.10"]
  router["Beryl router<br/>192.168.8.1"]
  box["Colocation box<br/>then Internet"]

  subgraph host["pve1: Linux router (ip_forward = 1)"]
    vmbr0["vmbr0<br/>192.168.8.10<br/>LAN side"]
    core{{"Kernel routing<br/>+ firewall + SNAT"}}
    vpub["vpub<br/>10.20.0.1"]
    vapp["vapp<br/>10.20.1.1"]
    vdata["vdata<br/>10.20.2.1"]
    vops["vops<br/>10.20.3.1"]
    vllm["vllm<br/>10.20.4.1"]
  end

  laptop -- "Wi-Fi" --> router
  router -- "cable, nic1" --> vmbr0
  router -- "Wi-Fi" --> box
  vmbr0 --> core
  core --> vpub & vapp & vdata & vops & vllm
  vapp -. "VM to Internet: SNAT out through vmbr0" .-> core
```

How to read it:
- **Laptop to a VM** (for example `10.20.1.50`): the laptop does not know that network, so its static route sends the packet to `192.168.8.10`. The host receives it on `vmbr0`, the kernel forwards it to the right bridge (`vapp`), and the firewall of that VM decides whether it is allowed.
- **VM to Internet**: the VM sends to its gateway (`10.20.1.1`). The host rewrites the source address to `192.168.8.10` (SNAT) and sends it out through `vmbr0` to the router, which does it again before the box. Replies come back the same way, in reverse.
- **VM to VM on another network**: the packet goes up to the host and back down to the other bridge. Nothing stops it except firewall rules, which is what steps 5 and 6 prove.
- If `ip_forward` is `0`, the box in the middle stops forwarding and everything except the host's own traffic fails.

```bash
sysctl net.ipv4.ip_forward
```

Expected: `net.ipv4.ip_forward = 1`. If it says `0`:

```bash
echo 'net.ipv4.ip_forward = 1' > /etc/sysctl.d/90-lab-forward.conf
sysctl --system | grep ip_forward
```

**Checkpoint**: the value is `1`.

## 2. Create the SDN zone and the five networks

> **Why**: each network (VNet) is a separate Layer-2 segment. Machines in different VNets cannot talk directly, only through the host, so the host's firewall rules decide what they may reach. `host/sdn-lab.sh` creates them in one go, so you can recreate them identically after a rebuild (infrastructure as code).
> **Threat**: one flat network means a compromised honeypot or proxy can talk straight to storage and CI.
> **Think**: the script sets `--snat 1` on each subnet. What does SNAT change about how a VM's traffic looks to the router and the Internet?

First, read the script (its comments explain each command):

```bash
cat host/sdn-lab.sh
```

What it does, line by line:
1. Installs `dnsmasq` and disables its default service: the SDN starts its own DHCP server per network instead.
2. Creates zone `lab`, type `simple` (single node), DHCP by dnsmasq, IP addresses tracked by Proxmox's own IPAM.
3. For each of `vpub vapp vdata vops vllm`, creates a VNet and its subnet `10.20.N.0/24`: gateway `.1` on the host, SNAT on, DHCP range `.100`–`.200`, and VMs told to use `1.1.1.1` for DNS.
4. Applies the whole SDN configuration.

Make sure nothing exists yet (the script is not safe to run twice):

```bash
pvesh get /cluster/sdn/zones      # expected: empty, or no zone called lab
```

Copy `host/sdn-lab.sh` to the host (paste its content into `nano /root/sdn-lab.sh` in the browser shell, or use `scp`), then run it:

```bash
bash /root/sdn-lab.sh
```

**Checkpoint**:

```bash
ip -br addr | grep -E '^v(pub|app|data|ops|llm)'
```

shows five interfaces with `10.20.0.1/24` to `10.20.4.1/24`. In the web UI, **Datacenter > SDN** shows zone `lab` with status `available`.

## 3. Reach the lab networks from your laptop

> **Why**: your laptop only knows `192.168.8.0/24`. A static route tells it "to reach `10.20.x.x`, send packets to the host `192.168.8.10`".
> **Threat**: none in itself, but routes added by hand are easy to forget. Write down where you added it.
> **Think**: why put the route on the laptop rather than on the router? Who else would be able to reach your lab VMs if the router had the route?

Add the route on your laptop (pick your OS; Windows and macOS need an admin terminal):

| OS | Command | Survives reboot? |
|---|---|---|
| Windows | `route -p add 10.20.0.0 mask 255.255.0.0 192.168.8.10` | Yes (`-p`) |
| Linux (NetworkManager) | `nmcli connection modify "<your Wi-Fi name>" +ipv4.routes "10.20.0.0/16 192.168.8.10"` then reconnect | Yes |
| macOS | `sudo route -n add -net 10.20.0.0/16 192.168.8.10` | No (re-run after reboot) |

**Checkpoint**: `ping 10.20.1.1` from the laptop gets replies (that is the host's gateway address on `vapp`).

## 4. Two throwaway test containers

> **Why**: you cannot trust a network you have not tested. Two small LXC containers (lighter than VMs, ready in seconds) let you test DHCP, Internet access and isolation. They are temporary, so creating them by hand is fine; everything permanent will go through Terraform.
> **Threat**: skipping tests means discovering isolation gaps after real services are running.
> **Think**: why test with *two* machines on *different* networks, rather than one?

Download a Debian container template (the exact file name changes over time, so list first):

```bash
pveam update
pveam available --section system | grep debian-13
pveam download local <file name from the list>
```

Create one container on `vapp` and one on `vdata` (replace `<template>` with the downloaded file name):

```bash
pct create 9901 local:vztmpl/<template> --hostname t-app  --pool lab \
  --memory 256 --rootfs local-lvm:2 --unprivileged 1 \
  --net0 name=eth0,bridge=vapp,ip=dhcp,firewall=1
pct create 9902 local:vztmpl/<template> --hostname t-data --pool lab \
  --memory 256 --rootfs local-lvm:2 --unprivileged 1 \
  --net0 name=eth0,bridge=vdata,ip=dhcp,firewall=1
pct start 9901 && pct start 9902
```

`firewall=1` on the network card means the firewall *can* filter it; it does nothing until the container's own firewall is enabled (step 6).

**Checkpoint**:

```bash
pct exec 9901 -- ip -4 -br addr show eth0    # an address in 10.20.1.100–200
pct exec 9902 -- ip -4 -br addr show eth0    # an address in 10.20.2.100–200
pct exec 9901 -- ping -c2 1.1.1.1            # Internet works
pct exec 9901 -- ping -c2 deb.debian.org     # DNS works
```

Note both addresses; below they are called `<APP_IP>` and `<DATA_IP>`.

## 5. Test 1: without container firewalls

> **Why**: first see the baseline. The host routes between VNets, so with no per-machine rules, everything can reach everything.
> **Threat**: believing that "separate networks" alone means isolation. They don't: routing joins them back together.
> **Think**: predict before running: will `t-app` reach `t-data`? Write your prediction in the journal.

```bash
pct exec 9901 -- ping -c2 <DATA_IP>
```

Then from your laptop: `ping <DATA_IP>`.

**Checkpoint**: record what happened. Expected: both work. That's the lesson: separation comes from firewall rules, not from the networks themselves.

## 6. Test 2: with the firewall enabled on `t-data`

> **Why**: this is what Terraform will do for every real VM: enable its firewall, default `DROP` inbound, attach security groups.
> **Threat**: a rule that looks right but does not apply (wrong group name, firewall not enabled at VM level) gives false confidence.
> **Think**: with only `sg-admin` attached, who should still be able to ping `t-data`, and who should not?

Create the container's firewall file:

```bash
cat > /etc/pve/firewall/9902.fw <<'EOF'
[OPTIONS]
enable: 1
policy_in: DROP

[RULES]
GROUP sg-admin
EOF
```

Wait a few seconds, then repeat:

```bash
pct exec 9901 -- ping -c2 -W2 <DATA_IP>     # from vapp: expected to FAIL
```

and from your laptop: `ping <DATA_IP>` (expected to **work**, because `sg-admin` allows ping from `192.168.8.0/24`).

Port scan for a fuller picture:

```bash
pct exec 9901 -- bash -c 'apt-get update -qq && apt-get install -y -qq nmap'
pct exec 9901 -- nmap -Pn -p 22,80,443,3900,8080 <DATA_IP>
```

Expected: all ports `filtered` (dropped by the firewall).

**Checkpoint**: an isolation table in your journal, for example:

| From → to | Before firewall | After firewall | Expected after |
|---|---|---|---|
| t-app → t-data (ping) | | | blocked |
| laptop → t-data (ping) | | | allowed |
| t-app → t-data (nmap ports) | | | filtered |
| t-app → Internet | | | allowed |

## 7. Clean up

> **Why**: test machines left running are forgotten, unpatched machines. Removing them keeps the lab equal to what is described in code.
> **Think**: in a company, how would you find "forgotten" machines that nobody owns any more?

```bash
pct stop 9901 && pct destroy 9901
pct stop 9902 && pct destroy 9902
rm -f /etc/pve/firewall/9902.fw
```

Keep the Debian template: it will be useful again.

## 8. Phase 2 exit criteria

Verified 2026-11-28 (see the journal entries of that date).

- [x] IP forwarding on
- [x] Zone `lab` and five VNets active, gateways `.1` present
- [x] Laptop route to `10.20.0.0/16` working
- [x] Containers got DHCP addresses and reached the Internet
- [x] Isolation table filled in, with results matching expectations
- [x] Test containers removed
- [x] Journal entry written

If any result differs from the expected one, stop and paste the output here before moving on: an unexpected result in this phase is a design problem, not a detail.

## 9. Known limitation: hosts can be discovered across networks

Found during test 2 (journal, 2026-11-28, step 6) and accepted for now.

From `t-app`, pinging an **empty** address on `vdata` (for example `10.20.2.150`) returns `Destination Host Unreachable` from the gateway `10.20.1.1`. Pinging the **firewalled** `t-data` returns nothing at all. So an attacker on one VNet can tell live hosts from empty addresses on another VNet, even though every packet to the live host is dropped: silence means "something is there", an error means "nothing is there".

> **Why it happens**: before forwarding a packet, pve1 asks "who has 10.20.2.x?" with ARP. ARP is Layer 2, so the IP firewall on `t-data` does not filter it and `t-data` answers. For an empty address nobody answers, ARP gives up after about 3 seconds, and pve1 sends ICMP host-unreachable back to the sender.
> **Think**: why did a first test with `ping -c2 -W2` miss this? (Hint: compare the wait time with the ARP timeout.)

| Option | How | Tradeoff |
|---|---|---|
| Accept (current choice) | Nothing | The attacker must already control a machine inside a VNet; hiding the host list only slows them down |
| Host OUT rule | Drop ICMP `host-unreachable` sent by pve1 towards `10.20.0.0/16` | Simple, but also hides real errors from legitimate clients, which makes debugging harder |
| VNet forward firewall | Filter traffic between VNets at the routing level instead of only at each guest | Cleanest, but a bigger change to the firewall design |

To revisit in phase 10 (security operations): decide between the options above, then re-run the empty-address ping from a VNet to confirm the fix. Tracked in the [roadmap](ROADMAP.md#open-questions).
