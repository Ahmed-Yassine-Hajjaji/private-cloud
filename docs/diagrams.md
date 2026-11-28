# Architecture diagrams

These diagrams are written in [Mermaid](https://mermaid.js.org/), so GitHub renders them directly from this file and they change in the same commit as the work they describe. Each one is validated with Mermaid Chart before it is committed.

The rule for this page: **a diagram shows what is built, or is clearly labelled as the plan.** New diagrams (self-service flow, Kubernetes platform, DevSecOps pipeline, observability) are added when the matching phase is actually deployed, not before.

Legend used below:

| Style | Meaning |
|---|---|
| Green box | Built and verified (see [journal](journal.md)) |
| Grey dashed box | Planned, not built yet |
| Yellow hexagon | A security checkpoint that traffic must pass |

## 1. Current state: the Proxmox host after Phase 1

**What it shows.** Everything that exists today: the router, the host, the datacenter firewall in front of the two management services (SSH and the web UI), the disk layout and the GPU that was checked for passthrough.

**Why it is drawn this way.** The firewall sits *between* the network card and the services, because that is how traffic really flows: every inbound packet hits the `DROP` default first, and only sources in the `management` set (the home LAN) reach SSH or the web UI. The admin laptop's arrow points at the firewall, not at the services, to make that visible. The GPU is shown because the IOMMU check is a Phase 1 result, but it is labelled "not passed through yet" since no VM uses it.

```mermaid
flowchart LR
  box["ISP box (shared flat)<br/>no port forwarding"]
  beryl["Beryl AX router, repeater mode<br/>192.168.8.1<br/>LAN 192.168.8.0/24"]
  laptop["Admin laptop<br/>SSH key + browser"]

  box -. Wi-Fi .- beryl
  beryl -. Wi-Fi .- laptop

  subgraph pve1["pve1.home.arpa · Proxmox VE 9.3 · Ryzen 7 5800X3D, 64 GB"]
    direction TB
    nic["nic1 → vmbr0<br/>192.168.8.10/24"]
    fw{{"Datacenter firewall<br/>cluster.home.fw<br/>inbound DROP<br/>management = 192.168.8.0/24"}}
    subgraph svc["Management services"]
      ssh["SSH :22<br/>named account, key only<br/>no root login"]
      ui["Web UI :8006<br/>two-factor auth"]
    end
    subgraph hw["Storage and devices"]
      disk["NVMe 465.8 GB<br/>local (ext4) + local-lvm (thin)"]
      gpu["RTX 4060<br/>IOMMU group 16, isolated<br/>not passed through yet"]
    end
    apt["no-subscription repos<br/>security updates via apt"]
    nic --> fw
    fw --> ssh
    fw --> ui
  end

  beryl == cable ==> nic
  laptop -. "SSH / HTTPS (allowed source)" .-> fw

  classDef gate fill:#fff3cd,stroke:#b8860b,color:#1b1b1b
  classDef done fill:#d4edda,stroke:#2e7d32,color:#1b1b1b
  class fw gate
  class beryl,nic,ssh,ui,disk,gpu,apt done
```

Details and checkpoints: [phase-1-host.md](phase-1-host.md), [firewall-explained.md](firewall-explained.md).

## 2. Target: the lab network (the plan)

> **Part plan, part current state.** Green boxes are built and tested (the SDN zone and its five VNets exist since Phase 2). Grey boxes, including every VM and the `vk8s` network, are planned; see the [roadmap](ROADMAP.md).

**What it shows.** How the single host will be split into isolated networks: one Proxmox SDN zone with one VNet per trust level (public, application, data, operations, Kubernetes, LLM), each a `/24` with its gateway at `.1` on the host, DHCP from dnsmasq, and SNAT to the Internet. The machines listed inside each VNet are the ones in the [plan](../plan.md), with their planned fixed addresses.

**Why it is drawn this way.**
- **The firewall is a single checkpoint above every VNet.** VNets are routed by the host, so isolation between them does not come from the network itself; it comes entirely from the Proxmox firewall and the `sg-*` security groups attached to each VM. Drawing every VNet behind that one hexagon makes the dependency obvious (and is why Phase 2 tests every pair with `nmap`).
- **Grouped by trust level, not by service type.** A compromised public proxy or honeypot in `vpub` should not see storage in `vdata`. The diagram is laid out so you can read the blast radius of each zone.
- **No inbound path from the Internet.** The ISP box has no port forwarding, so the only way in from outside is Tailscale, which connects *outbound* and makes `pve1` a subnet router for `10.20.0.0/16`.

```mermaid
flowchart TB
  internet((Internet))
  box["ISP box (shared flat)<br/>no port forwarding"]
  beryl["Beryl AX router, repeater mode<br/>192.168.8.1 · LAN 192.168.8.0/24"]
  laptop["Admin laptop<br/>route 10.20.0.0/16 via 192.168.8.10"]
  ts["Tailscale (planned, phase 2b)<br/>outbound only, for remote admin"]

  internet --- box
  box -. Wi-Fi .- beryl
  beryl -. Wi-Fi .- laptop

  subgraph pve1["pve1 · Proxmox VE 9 · 192.168.8.10"]
    vmbr0["vmbr0 bridge<br/>192.168.8.10"]
    fw{{"Proxmox firewall<br/>inbound DROP by default<br/>sg-* groups per VM"}}
    subgraph zone["SDN zone lab (built 2026-11-28): simple, dnsmasq DHCP, pve IPAM · gateway .1 + SNAT on the host"]
      direction LR
      subgraph vpub["vpub 10.20.0.0/24"]
        proxy["proxy-01 .10<br/>Caddy + console"]
        hp["hp-01 .20<br/>honeypot"]
      end
      subgraph vapp["vapp 10.20.1.0/24"]
        api["api-01 .10<br/>Go API"]
        vms["vm-* .100-.200<br/>client VMs"]
      end
      subgraph vdata["vdata 10.20.2.0/24"]
        s3["s3-01 .10<br/>Garage S3"]
      end
      subgraph vops["vops 10.20.3.0/24"]
        ci["ci-01 .10<br/>GitLab runner"]
        sec["sec-01 .12<br/>Wazuh"]
      end
      subgraph vk8s["vk8s 10.20.5.0/24 (planned, K1)"]
        k3s["k3s-01..03<br/>k3s cluster"]
      end
      subgraph vllm["vllm 10.20.4.0/24"]
        llm["llm-01 .10<br/>vLLM + RTX 4060"]
      end
    end
  end

  beryl == cable ==> vmbr0
  ts -. subnet router .-> vmbr0
  vmbr0 --> fw
  fw --> vpub
  fw --> vapp
  fw --> vdata
  fw --> vops
  fw --> vk8s
  fw --> vllm

  classDef done fill:#d4edda,stroke:#2e7d32,color:#1b1b1b
  classDef planned fill:#f5f5f5,stroke:#9e9e9e,stroke-dasharray:5 4,color:#424242
  classDef gate fill:#fff3cd,stroke:#b8860b,color:#1b1b1b
  class beryl,vmbr0,laptop done
  style zone fill:#eef7ef,stroke:#2e7d32
  style vpub fill:#d4edda,stroke:#2e7d32
  style vapp fill:#d4edda,stroke:#2e7d32
  style vdata fill:#d4edda,stroke:#2e7d32
  style vops fill:#d4edda,stroke:#2e7d32
  style vllm fill:#d4edda,stroke:#2e7d32
  style vk8s fill:#f5f5f5,stroke:#9e9e9e,stroke-dasharray:5 4
  class fw gate
  class ts,proxy,hp,api,vms,s3,ci,sec,k3s,llm planned
```

The firewall hexagon exists today (Phase 1). Phase 2 proved it is the only thing separating the VNets: with a guest firewall and `sg-admin`, traffic from another VNet is dropped. Reasoning and alternatives for every network choice: [network-design.md](network-design.md).
