# Private cloud on Proxmox VE

A self-hosted **IaaS private cloud** being built on a single gaming PC: virtual machines and S3 object storage on demand, like AWS EC2 and S3, plus a Kubernetes platform with GitOps, observability and a DevSecOps pipeline. The goal is to have everything **described as code** and changed through reviewed merge requests.

The project started during a summer 2026 internship and continues as a personal lab. It is built and documented step by step, with the reasoning, alternatives and trade-offs behind each decision, so the repository doubles as a learning log. **This repository only contains work that has actually been done**: code and configuration are added phase by phase, as each phase is built and verified.

> **Status (November 2026):** phases 1 (the Proxmox host) and 2 (the lab networks) are done. Everything after them is planned. See [Status](#status).

## What this project aims to demonstrate

- **Infrastructure as code**: Terraform (bpg/proxmox provider) for VMs, networks and per-VM firewall rules. Ansible for configuration. Versioned host and image scripts.
- **GitOps self-service**: a small API that never touches the infrastructure directly, but opens a merge request on a Terraform variables file ([ADR-003](docs/adr/003-gitops-self-service.md)).
- **Security by design**: least-privilege API tokens split between plan and apply, a segmented network (one VNet per trust level), default-deny firewall, key-only SSH, no secrets in Git.
- **Kubernetes platform**: k3s, Argo CD, Helm, kube-prometheus-stack, Loki, Alertmanager to Discord, Jenkins with a blocking Trivy scan, SOPS with age.
- **Engineering discipline**: architecture decision records, an audit of version 1 (22 findings) that shaped this design, a lab journal, and an exit checklist before each phase moves on.

## What is built today

![Architecture diagram: an admin laptop reaches the Proxmox host pve1 through a travel router on the LAN, or through Tailscale from outside. The host firewall drops everything except SSH and the web UI from the management set. One VM, mon-01, runs in the SDN zone, cloned from a Debian 13 template. The other lab VMs are planned.](docs/diagrams/pve1-today.png)

The host firewall only guards pve1's own services, SSH and the web UI. Traffic to a VM is routed past it and is filtered by that VM's own firewall instead, which is why mon-01 has one. Tailscale connects outbound, so the ISP box needs no open port. The VMs in the dashed card come with the phases in [Status](#status).

### Networks

![Network map: the admin laptop reaches the lab through the travel router at home or through Tailscale from outside. pve1 routes 10.20.0.0/16 to five VNets, vpub, vapp, vdata, vops and vllm, each a /24 with its gateway at .1. Only mon-01 on vops runs today, and vk8s 10.20.5.0/24 is planned.](docs/diagrams/lab-network-vnets.png)

Each trust level gets its own VNet, so a compromised public proxy in `vpub` would still have to get past a firewall rule to reach storage in `vdata`. The laptop reaches the VNets through a static route to pve1 at home, or through the `10.20.0.0/16` route pve1 advertises on Tailscale. Reasons and alternatives for each choice are in the [network design](docs/network-design.md).

### Firewall

![Firewall test diagram: with its guest firewall on, t-data on vdata answers ping from the admin laptop on the home LAN, allowed by sg-admin, while ping and nmap from t-app on vapp are dropped. Before the firewall was on, both got through.](docs/diagrams/vnet-isolation-test.png)

The Phase 2 test showed that VNets alone isolate nothing: pve1 routes between them, and a container on `vapp` pinged one on `vdata` until the guest firewall was turned on. Every VM therefore runs with `policy_in: DROP` and only the `sg-*` groups it needs.

![Firewall diagram for mon-01: the admin laptop, on the home LAN or Tailscale, reaches the web UIs of Grafana, Prometheus, Alertmanager and Alloy but is dropped on Loki's port 3100. A lab source on vops reaches Loki on 3100 but is dropped on the web UIs.](docs/diagrams/mon-01-firewall.png)

On mon-01, `sg-mon` opens the web UIs to the admin and Loki's push port to the lab, and nothing else. Both sides were tested. The first test showed that Tailscale's own iptables chains let its traffic skip the Proxmox firewall, which `tailscale set --netfilter-mode=off` fixed. The full story is in the [lab journal](docs/journal.md).

### Monitoring

![Data-flow diagram of mon-01: Alloy pushes the journal and Docker logs to Loki, Prometheus pulls node-exporter every 30 seconds and sends alerts to Alertmanager, which notifies a Discord channel. Grafana queries Loki and Prometheus for the admin's browser. Scraping Scaphandre on pve1 and logs from other lab VMs are planned.](docs/diagrams/mon-01-data-flow.png)

The arrows show who opens each connection, which is what the firewall has to allow. Prometheus pulls, so no other VM needs to reach port 9090. Alloy pushes, so Loki's 3100 is the one port the lab can reach. Setup and the first incident drill are in the [AIOps 1 guide](docs/aiops-1-monitoring.md).

The planned end state, with the Kubernetes platform and the self-service API, is described in the [plan](plan.md) and the [architecture diagrams](docs/diagrams.md). The [network design](docs/network-design.md) has the reasoning behind each network choice.

## Planned tech stack

| Area | Tools |
|---|---|
| Virtualisation | Proxmox VE 9 (KVM), SDN (simple zone, dnsmasq DHCP), Proxmox firewall |
| Infrastructure as code | Terraform with `bpg/proxmox`, cloud-init, Ansible |
| CI/CD and GitOps | GitLab CI, Argo CD, Helm, Jenkins |
| Kubernetes | k3s (1 server + 2 agents), Traefik, cert-manager |
| Application | Go REST API, static web console, Caddy reverse proxy |
| Storage and backups | Garage (S3-compatible), vzdump, offsite copy, tested restores |
| Observability | Prometheus, Loki, Grafana, Alloy, Alertmanager to Discord |
| Security | Least-privilege tokens, ansible-vault, SOPS + age, Trivy, Lynis, Wazuh, cosign and Kyverno |
| Remote access | Tailscale subnet router (no public IP, no open ports) |
| LLM (optional) | GPU passthrough, vLLM |

**Hardware:** Ryzen 7 5800X3D (8 cores), 48 GB DDR4, 512 GB NVMe, RTX 4060 8 GB, behind a GL.iNet Beryl AX travel router.

## Status

Legend: ✅ done · 🟡 in progress · 📌 planned

| Phase | Content | Status |
|---|---|---|
| 0. Prerequisites | SSH key, repositories, domain, revoke v1 secrets | 🟡 |
| 1. Host | Repos, admin account + 2FA, key-only SSH, firewall, IOMMU (GPU isolated) | ✅ 2026-11-28 (memory fault fixed 2026-12-10, see the [RAM postmortem](docs/postmortem-ram.md)) |
| 2. Network | SDN zone, VNets, isolation tests | ✅ 2026-11-28 |
| 2b. Remote access | Tailscale subnet router | ✅ 2026-12-10 |
| 3. Images and bootstrap | Cloud-image templates, tokens, first apply | 🟡 Debian 13 template built and tested 2026-12-11 |
| AIOps 1. Monitoring VM | Prometheus, Loki, Alloy, Grafana, Alertmanager to Discord on `mon-01` | ✅ 2026-12-11 ([guide](docs/aiops-1-monitoring.md)) |
| AIOps 2. Energy and carbon | Scaphandre on the host, watts per VM, gCO2e with French grid factors | 🟡 written and tested off the lab ([guide](docs/aiops-2-energy.md)) |
| 4. Config and CI/CD | Ansible roles, GitLab CI GitOps pipeline | 📌 |
| K1. Kubernetes | k3s, Argo CD, API Helm chart over HTTPS | 📌 |
| K2. Observability | kube-prometheus-stack, Loki, Discord alerts | 📌 |
| K3. DevSecOps pipeline | Jenkins, BuildKit, Trivy gate, SOPS + age | 📌 |
| 4b. Backups | vzdump, offsite copy, timed restore | 📌 |
| 5 to 11 | Vault, Keycloak, self-service v3, supply chain, policy as code, security ops, rebuild from Git | 📌 |

The detailed table is [docs/ROADMAP.md](docs/ROADMAP.md). Verified results are logged in the [lab journal](docs/journal.md).

## Repository layout

| Path | Content |
|---|---|
| `monitoring/` | The mon-01 monitoring stack: Docker Compose, Prometheus rules and their tests, Loki, Alloy, Alertmanager, Grafana provisioning and dashboards |
| `ansible/` | Playbooks and roles. First one: `energy.yml` (Scaphandre on pve1, energy rules and dashboard on mon-01) |
| `host/` | Proxmox host configuration: datacenter firewall (home and VPN variants), mon-01 VM firewall, network interfaces example, SDN zone and VNets script |
| `docs/` | Phase guides, network and firewall design, ADRs, history, roadmap, journal |
| `plan.md` | The full architecture plan: goals, resource budget, phases, exit criteria |

Folders such as `infra/` and the API arrive with the phase that builds them.

## Documentation

- [Architecture plan](plan.md) and [roadmap](docs/ROADMAP.md)
- Phase guides: [1. Host](docs/phase-1-host.md), [2. Network](docs/phase-2-network.md), [2b. Remote access](docs/phase-2b-remote-access.md), [3. Images](docs/phase-3-images.md), [AIOps 1. Monitoring VM](docs/aiops-1-monitoring.md), [AIOps 2. Energy and carbon](docs/aiops-2-energy.md)
- [Network design](docs/network-design.md) and [firewall explained line by line](docs/firewall-explained.md)
- [Architecture diagrams](docs/diagrams.md): what is built today and the target network
- [Architecture decision records](docs/adr/)
- [History and lessons from version 1](docs/HISTORY.md)
- [Lab journal](docs/journal.md)
- [RAM postmortem](docs/postmortem-ram.md): how a faulty memory stick was found and isolated

## Security rule

No secrets in this repository. Tokens and passwords live in a password manager, in masked CI variables, or in encrypted `ansible-vault` / SOPS files. Example files (`*.example`) contain placeholders only.
