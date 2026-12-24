# Roadmap

> Phases and checkpoints come from [plan.md §7](../plan.md). The Kubernetes track (K1 to K3) is described in the plan. Updated 2026-11-28.

Legend: ✅ done · 🟡 in progress · 📌 planned

| Order | Phase | Content | Status |
|---|---|---|---|
| 1 | 0. Prerequisites | Revoke v1 secrets, SSH key, GitLab repo + GitHub mirror, domain | 🟡 (domain bought. Revocation to confirm) |
| 2 | 1. Host | IP reservation, repos, admin + 2FA, key-only SSH, firewall, `lab` pool, IOMMU | ✅ 2026-11-28, exit checklist verified ([journal](journal.md)) |
| 3 | 2. Network | SDN zone, VNets (add `vk8s` 10.20.5.0/24 for K1), isolation tests | ✅ 2026-11-28, five VNets. `vk8s` added with K1 |
| 4 | 2b. Remote access | Tailscale subnet router | ✅ 2026-12-10 |
| 5 | 3. Images and bootstrap | Templates, tokens, first local apply, internal DNS | 🟡 Debian 13 template done 2026-12-11 |
| 5b | **AIOps 1. Monitoring VM** | mon-01: Prometheus, Loki, Alloy, Grafana, Alertmanager to Discord ([ADR-011](adr/011-monitoring-vm-before-kubernetes.md)) | ✅ 2026-12-11 |
| 5c | **AIOps 2. Energy and carbon** | Scaphandre on pve1 (Ansible), power per VM, gCO2e with French grid factors, Grafana dashboard ([guide](aiops-2-energy.md), [ADR-012](adr/012-scaphandre-on-the-host.md)) | 🟡 written and tested off the lab, not yet deployed |
| 6 | 4. Config and CI/CD | Ansible, GitLab CI GitOps pipeline, state split | 📌 |
| 7 | **K1. Kubernetes** | k3s 1 server + 2 agents, Ansible SSH hardening + k3s roles, Argo CD, Go API Helm chart over HTTPS | 📌 |
| 8 | **K2. Observability** | kube-prometheus-stack, Loki, dashboards in Git, Discord alerts, dead man's switch. `mon-01` retired | 📌 |
| 9 | **K3. DevSecOps app pipeline** | Jenkins (JCasC, pod agents), BuildKit, Trivy gate, push, Argo CD deploy, SOPS + age | 📌 |
| 10 | 4b. Backups | HDD + SSD storages, vzdump, offsite copy, timed restore (in parallel as soon as disks are in) | 📌 |
| 11 | 5. Vault | GitLab OIDC → Vault, SSH CA | 📌 |
| 12 | 6. Identity | Keycloak, MFA, OIDC on console, Grafana, Proxmox | 📌 |
| 13 | 7. Self-service v3 | Garage, async API, auto-merge, **namespaces as a service** | 📌 |
| 14 | 8. Supply chain | gitleaks, Semgrep, Trivy, SBOM, **cosign in Jenkins + Kyverno admission** | 📌 |
| 15 | 9. Policy as code | Conftest rules with tests | 📌 |
| 16 | 10. Security ops | Lynis, kube-bench, Wazuh, honeypot, **chaos game day** | 📌 |
| 17 | 11. Rebuild and showcase | Timed rebuild from Git (VMs and cluster), English README, demo | 📌 |
| — | LLM module (optional) | GPU passthrough, vLLM. Then GPU node joins k3s | 📌 |

## Hardware

- RAM: 48 GB (3 x 16 GB) at 3200 MT/s after one faulty stick was removed. Full memtest passed on 2026-12-10, see the [RAM postmortem](postmortem-ram.md). Long term: a matched kit.
- BIOS updated to 7C56v1M2 (2026-11-25). IOMMU still verified.
- Second SSD and backup HDD: confirm what is installed before phase 4b.

## Open questions

- Confirm the 2026-11-27 decisions in plan.md §10 (Jenkins/GitLab CI split, single monitoring plane, SOPS alongside Vault, GitLab registry).
- Cross-VNet host discovery via ICMP host-unreachable (found in Phase 2, see [phase-2-network.md §9](phase-2-network.md#9-known-limitation-hosts-can-be-discovered-across-networks)): accepted for now. Choose a fix in phase 10.
