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

## Target architecture

This is the planned end state, not what is deployed today.

```mermaid
flowchart TB
  user([User]) -->|HTTPS| proxy
  admin([Admin laptop]) -->|SSH, web UI, Tailscale| pve
  subgraph pve[Proxmox VE 9 host: gateways, NAT, firewall, DHCP]
    subgraph vpub[vpub 10.20.0.0/24]
      proxy[proxy-01<br/>Caddy + console]
    end
    subgraph vapp[vapp 10.20.1.0/24]
      api[api-01<br/>Go API]
      vms[vm-*<br/>client VMs]
    end
    subgraph vdata[vdata 10.20.2.0/24]
      s3[s3-01<br/>Garage S3]
    end
    subgraph vops[vops 10.20.3.0/24]
      ci[ci-01<br/>GitLab runner]
    end
    subgraph vk8s[vk8s 10.20.5.0/24]
      k3s[k3s-01..03<br/>Argo CD, Prometheus,<br/>Loki, Jenkins]
    end
    subgraph vllm[vllm 10.20.4.0/24]
      llm[llm-01<br/>RTX 4060, vLLM<br/>optional]
    end
  end
  gitlab[(GitLab<br/>repo, CI, Terraform state)]
  ci <-->|pipelines| gitlab
  api -->|merge request| gitlab
  proxy --> api
  k3s -.->|Argo CD sync| gitlab
```

Details: [architecture diagrams](docs/diagrams.md) (current host state and target network, with the reasoning behind each), [network design](docs/network-design.md) and the full [plan](plan.md).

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
