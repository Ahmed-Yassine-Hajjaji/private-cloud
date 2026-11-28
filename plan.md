# Private Cloud Architecture Plan

> October 2026. Proxmox VE is already installed on the lab PC; nothing else is deployed yet. This plan builds on lessons from version 1. It consolidates the architecture notes, [docs/ROADMAP.md](docs/ROADMAP.md) and the [ADRs](docs/adr/), and fills what was missing: identity, secrets, offsite backups, DNS, a resource budget and end-of-project criteria.
>
> **Project rule: everything is written in English (documents, code comments, commits). The former French files were translated on 2026-11-28 so the repository can be published as a portfolio.**
>
> Decisions taken on 2026-10-18 are listed in §10. Items still marked **[TO DECIDE]** have a default so work is not blocked.

## 1. Goals

| # | Goal | Success measure |
|---|---|---|
| G1 | Self-service IaaS: VMs and object storage on demand | A compliant VM request from the console is running **within minutes, with no human action**; non-compliant requests wait for approval |
| G2 | Everything as code (GitOps) | The whole platform can be rebuilt from the repository plus backups, following a written procedure |
| G3 | Secure by default | Firewall in DROP, segmentation verified with `nmap`, no secrets in Git, least-privilege and short-lived credentials |
| G4 | Operable | Monitoring, alerts, backups restored at least once |
| G5 | Documented | Project report, up-to-date ADRs, logbook, rebuild runbooks |
| G6 | DevSecOps (main focus) | Security gates block the pipeline on real findings; policies checked before every apply; secrets in Vault; before/after hardening scores |
| G7 | Showcase | Public English repo (GitHub mirror) that a recruiter understands in two minutes: diagram, demo, measured results |
| G8 | LLM inference (optional module) | TTFT measured with and without prefix caching; can be started at any time, see §7.2 |
| G9 | Kubernetes platform (CV projects) | 3-node k3s cluster managed by Argo CD; app delivered by a Jenkins pipeline that blocks critical CVEs; one monitoring plane with alerts on Discord. Exit criteria in docs/kubernetes-devsecops-track.md |

**Out of scope**: multi-node high availability, multi-tenant billing, direct public exposure from the shared flat's connection.

## 2. Hardware and hosting assumptions

| Item | Assumption | Consequence |
|---|---|---|
| Host | Gaming PC: Ryzen 7 5800X3D (8c/16t), MSI MPG B550 GAMING PLUS (MS-7C56), 32 GB DDR4-3600, 512 GB NVMe, RTX 4060 8 GB; **Proxmox VE 9.2.2 already installed** (ext4 root 96 GB + 338 GB LVM-thin, audited 2026-10-13, see [docs/phase-1-host.md](docs/phase-1-host.md)) | Single node, no HA. No integrated GPU and **no KVM**: once the RTX 4060 is passed through, the host has no local display after boot (see §9) |
| Hardware arriving (~early November) | +1 TB HDD, +512 GB SSD, +32 GB RAM (64 GB total). **Update 2026-11-25: 64 GB installed and working at 3200 MT/s (memtest pending)** | Backups get their own disk; everything fits in RAM at once (see budget below) |
| Network | GL.iNet Beryl AX (GL-MT3000, Wi-Fi 6) as repeater, private LAN 192.168.8.0/24, router at .1, DHCP pool up to .249, no public IP. **No switch, no KVM**: the router is the only network device | Remote access through outbound connections only (ADR-008). Host IP `192.168.8.10` must be reserved on the router |
| Availability | PC is sometimes switched off | Backups catch up on missed runs (`repeat-missed`), tolerant alerts |
| Forge | **GitLab (SaaS) is the main forge**: repository, CI, Terraform state. **Public GitHub mirror** for the showcase | External dependency accepted; the runner is local (`ci-01`); only GitLab triggers deployments |
| Domain | **A public domain is bought now** (see §4.2) | Valid certificates with no open port (DNS-01) |

### Resource budget (64 GB after the upgrade)

| Block | VMs | RAM | Disk |
|---|---|---|---|
| Proxmox host | — | ~3 GB | ~30 GB (system SSD) |
| Core platform | proxy, api, s3, ci (`mon-01` retired, see §4.7) | 8 GB | 92 GB |
| Kubernetes (phases K1–K3) | `k3s-01` server, `k3s-02`/`03` agents | 16 GB | 150 GB |
| Identity | `id-01` (Keycloak + PostgreSQL) | 2 GB | 15 GB |
| Secrets | `vault-01` (Vault, integrated storage) | 1 GB | 10 GB |
| Client VMs | 3–4 small ones | ~6 GB | 80 GB |
| **Core subtotal** | | **~36 GB** | **~380 GB** |
| Security ops | sec-01 (Wazuh), hp-01 | +9 GB | +70 GB |
| LLM module (optional) | llm-01 (GPU) | +16 GB | +80 GB |
| **Everything running** | | **~61 GB of 64 (too tight)** | **~530 GB** |

**Rule with the cluster added**: do not run security ops and the LLM module at full size at the same time. Put the k3s node disks on `ssd2-lvm` once the second SSD is in, because Prometheus and Loki write constantly.

**Until the upgrade (32 GB)**: run the core plus Keycloak and Vault (~24 GB); do not start security ops or the LLM module yet.

**Disk layout after the upgrade**

| Disk | Role | Proxmox storage |
|---|---|---|
| 512 GB NVMe (current) | Proxmox system, templates, infrastructure VMs | `local`, `local-lvm` |
| 512 GB SSD (new) | Client VMs, security ops, LLM VM | `ssd2-lvm` (LVM-thin) |
| 1 TB HDD (new) | Backups only (vzdump, config archives). An HDD is slow for VMs but fine for sequential backup writes | `backup` (directory) |

**RAM upgrade note**: four DIMMs on a B550 board sometimes cannot hold 3600 MT/s. If the host is unstable after the upgrade, lower the memory speed in the BIOS and run a memory test before trusting it.

## 3. Overview

```mermaid
flowchart TB
  subgraph ext[Outside]
    gl[(GitLab SaaS<br/>repo, CI, state)]
    gh[(GitHub mirror<br/>showcase)]
    dns[(Domain DNS<br/>DNS-01 only)]
    off[(Offsite copy<br/>of backups)]
    ts[Tailscale]
  end
  subgraph host[pve1: Proxmox VE 9, SDN, firewall]
    subgraph vpub
      proxy[proxy-01<br/>Caddy, console]
      hp[hp-01 honeypot]
    end
    subgraph vapp
      api[api-01 Go API]
      id[id-01 Keycloak]
      vm[vm-* client VMs]
    end
    subgraph vdata
      s3[s3-01 Garage]
    end
    subgraph vops
      ci[ci-01 runner]
      vault[vault-01 Vault]
      sec[sec-01 Wazuh]
    end
    subgraph vllm
      llm[llm-01 vLLM + GPU]
    end
    subgraph vk8s
      k3s[k3s-01..03<br/>Argo CD, Jenkins,<br/>kube-prometheus-stack, Loki]
    end
  end
  gl -->|push mirror| gh
  ci <--> gl
  ci -->|GitLab OIDC login| vault
  k3s -->|Argo CD polls| gl
  api -->|merge request| gl
  proxy -->|ACME DNS-01| dns
  host -->|vzdump + encrypted copy| off
  host -.-> ts
```

## 4. Core services

### 4.1 Compute
- **Proxmox VE 9** (KVM), node `pve1`, pool `lab` carrying all ACLs (ADR-009).
- **4 cloud-init templates**: Ubuntu 24.04, Debian 13, AlmaLinux 9, Rocky 9, CPU type `x86-64-v2-AES` (ADR-006), built by `images/build.sh` and tested by `images/test.sh`.
- **Terraform** (provider `bpg/proxmox`) creates, **Ansible** configures (ADR-010). One `vm` module for both infrastructure and client VMs.
- Client VM quotas: 1–4 vCPU, 512–8192 MB, 20 GB disk, `vapp` network only.

### 4.2 Networking, DNS and TLS
- SDN zone `lab` (simple, dnsmasq DHCP, pve IPAM), 5 VNets `10.20.{0..4}.0/24`, gateway `.1` and SNAT on the host (`host/sdn-lab.sh`). Detailed reasoning: [docs/network-design.md](docs/network-design.md).
- Proxmox firewall: inbound DROP at cluster level, per-role security groups attached by Terraform. At home, use `host/cluster.home.fw`.
- **Domain (decided: buy one)**. Domain: **`ahmedyassinehajjaji.dev`** (bought 2026-10-18). Layout:
  - `ahmedyassinehajjaji.dev`: public portfolio or README page (optional), the link you put on your CV.
  - `*.lab.ahmedyassinehajjaji.dev`: lab services (`console.lab…`, `id.lab…`, `vault.lab…`, `grafana.lab…`). **Not published in public DNS**: they resolve only inside the lab (internal DNS), so nothing at home is exposed.
  - Certificates: Caddy obtains **one wildcard certificate `*.lab.ahmedyassinehajjaji.dev`** through the ACME DNS-01 challenge, using a DNS API token scoped to that one zone (stored in Vault). Why a wildcard: every public certificate is logged in Certificate Transparency logs, so per-host certificates would publish the names of all your internal services.
  - Caddy needs a DNS provider module for DNS-01, which means a custom Caddy build (`xcaddy`) built and scanned in CI.
- **Internal DNS**: a small Unbound (or the SDN dnsmasq) answers for `lab.ahmedyassinehajjaji.dev` with the internal IPs; the workstation uses it through the static route. The old `home.arpa` names stay valid for the host itself (`pve1.home.arpa`).

### 4.3 Storage
- **Block**: `local-lvm` on the system NVMe (ADR-007) for infrastructure VMs; `ssd2-lvm` on the new SSD for client, security and LLM VMs.
- **Object**: Garage on `s3-01`, replication factor 1 (ADR-004). Uses: user buckets, artifacts, application-level backups.

### 4.4 Identity and access (decided: Keycloak)
Target: **one identity provider for people**, using OIDC; **Vault for machines**.

- `id-01` in `vapp`: Keycloak in production mode with a local PostgreSQL, published as `id.lab.ahmedyassinehajjaji.dev` through Caddy.
- Realm `lab`, with groups `lab-admins` and `lab-users`. Group membership drives authorization in each client.
- OIDC clients: console + API (users see and request only their own VMs), Grafana (admins edit, users view), Proxmox (OpenID realm for admins), GitLab is not connected (SaaS, keeps its own accounts).
- Hardening: admin console reachable only from the admin network, MFA (TOTP or WebAuthn) required for `lab-admins`, short token lifetimes, brute-force detection on.
- Fallback: the named Proxmox account with TOTP from Phase 1 remains the break-glass access if Keycloak is down.
- **Why Keycloak** over Authelia: industry standard you will meet in internships; full OIDC/SAML server with realms, groups and MFA. Cost: ~2 GB of RAM with its database, and more to harden. Write this up as ADR-011.

### 4.5 Secrets (decided: HashiCorp Vault)
- `vault-01` in `vops`, integrated storage (Raft), TLS with the lab wildcard certificate, audit log shipped to Loki.
- **CI authentication without stored secrets**: GitLab CI jobs request an OIDC ID token (`id_tokens`), and Vault's JWT auth method trusts GitLab and maps each project and branch to a policy. A merge request job gets a read-only policy; only `main` gets the write policy. Nothing long-lived sits in GitLab CI variables.
- **What lives in Vault**: Proxmox API tokens (KV, rotated by a scheduled job), GitLab robot token, Garage keys, DNS API token, Discord webhook URL, Ansible secrets (replacing `ansible-vault`).
- **Truly short-lived credentials** (what makes Vault worth it):
  - **SSH certificates**: Vault's SSH secrets engine signs your public key for a few hours; hosts trust the Vault CA instead of `authorized_keys`.
  - **Database credentials**: the database secrets engine creates a temporary PostgreSQL user for Keycloak's database.
- Correction to an earlier claim: Vault has **no built-in Proxmox secrets engine**, so Proxmox tokens themselves are stored and rotated, not generated per job. What is short-lived is the CI job's access to Vault.
- **Unseal keys and root token**: generated once, stored offline (password manager + paper), never in Git or on the host. Vault goes live only after backups exist (Vault data loss means losing every secret).
- Write this up as ADR-012.

### 4.6 Backups (once the new disks arrive)
3-2-1 rule: the copy on the 1 TB HDD protects against an SSD failure; the offsite copy protects against losing the PC.

| Level | What | Where | Frequency / retention |
|---|---|---|---|
| 1 | vzdump zstd snapshots of all VMs | 1 TB HDD, `backup` storage | Nightly, 7 daily + 4 weekly |
| 2 | Archive of `/etc/pve`, network, firewall | Same (`host/backup-etc-pve.*`) | Nightly, 30 days |
| 3 | Vault Raft snapshot | Same, then offsite | Nightly |
| 4 | Encrypted copy (restic) of **what cannot be rebuilt from code only**: Vault snapshot, Keycloak database dump, `/etc/pve` archive, journal and measurements (< 1 GB) | Online S3-compatible bucket on a free tier (~10 GB free at providers such as Backblaze B2 or Cloudflare R2; check current terms) | Weekly |
| — | Repository and Terraform state | GitLab (already offsite) | — |

**Before the disks arrive**: Git already holds everything that is code; the nightly `/etc/pve` archive runs on the system disk and is copied to the workstation. No stateful service (Garage data, Keycloak database, Vault) goes into real use before level 1 works.

**Offsite (decided)**: online bucket, encrypted on the PC before upload, free tier. Full VM images stay local only: VMs are rebuilt from Git, which phase 11 proves. Why encrypt even though it is a lab: the Vault snapshot and Keycloak dump are sensitive.
Exit criterion: **a full restore of one VM, tested and timed**, recorded in the logbook.

### 4.7 Monitoring (changed 2026-11-27: one plane, inside k3s)
**Before**: Alloy on each VM pushed to `mon-01` (docker-compose Prometheus, Loki, Grafana), alerts on Telegram.
**Now**: `mon-01` is retired. kube-prometheus-stack and Loki run in the k3s cluster, deployed by Argo CD (phase K2). Alloy on each VM and on the Proxmox host **pushes** metrics (remote write) and logs to the cluster, so no new inbound firewall rule is needed. Host metrics include `prometheus-pve-exporter` bound to localhost with a read-only `PVEAuditor` token. Alerts go to **Discord**: node down, disk > 85%, CrashLoopBackOff, silent machine, memory saturation, missed backup, failed apply, Vault sealed. Because the monitoring now lives inside what it monitors, the always-firing `Watchdog` alert goes to an external heartbeat service, which warns you if alerts stop arriving.
Why and alternatives: docs/kubernetes-devsecops-track.md §5.

### 4.8 Self-service, redesigned: policy-driven GitOps

**Problem with v2**: every VM request waits for a human merge, then a manual apply, and Terraform plans the whole infrastructure each time. That is slow and does not feel like a cloud.

**v3 principle: guardrails, not gates.** Git stays the source of truth, but **policy decides**, not a person, for requests that are inside the rules.

```mermaid
sequenceDiagram
  actor U as User (Keycloak login)
  participant A as Go API
  participant G as GitLab
  participant R as Runner
  participant P as Proxmox
  U->>A: POST /vms
  A->>A: validate, check user quota
  A->>G: branch + commit + MR (robot account)
  A-->>U: 202 Accepted, request id
  G->>R: MR pipeline: validate, plan, Conftest policy, scope check
  alt compliant (e.g. ≤2 vCPU, ≤4 GB, allowed image, under quota)
    R->>G: mark MR "auto-approved"
    G->>G: auto-merge when pipeline succeeds
    G->>R: main pipeline: apply (clients state only, automatic)
  else outside policy
    G-->>U: waits for a lab-admin approval
  end
  R->>P: terraform apply
  G-->>A: webhook: pipeline status
  A-->>U: status planned / applying / running (console updates live)
```

Changes from v2:
1. **Split the Terraform state**: `infra/` (platform VMs, manual apply, human review) and `clients/` (client VMs, automatic apply). A client request can never touch the platform, and each apply is small and fast.
2. **Policy as code decides auto-approval**: Conftest (OPA) rules on the plan JSON. The same rules power phase 8.
3. **Scope check**: a CI job fails any robot MR that changes a file other than the clients' tfvars file. This is the control that makes auto-merge safe.
4. **Asynchronous API**: `POST /vms` returns a request id; GitLab webhooks update a status (`pending → planned → approved → applying → running` or `rejected`); the console shows it live instead of the user refreshing.
5. **Per-user ownership and quotas**: the user identity comes from the Keycloak token; quotas are enforced both in the API and in policy (defense in depth).

What this shows on a CV: platform engineering (self-service with guardrails), policy as code, and secure automation, all of which mirror how internal cloud platforms work.

**Kubernetes namespaces as a service (added 2026-11-27)**: the same flow also serves namespace requests. The API writes a folder under `platform-gitops/tenants/`; an Argo CD ApplicationSet creates the namespace with a ResourceQuota, a LimitRange, a default-deny NetworkPolicy and RBAC bound to the user's Keycloak group. This is differentiator D1 in docs/kubernetes-devsecops-track.md §7.

**Stretch option**: a Kubernetes operator in Go (`VirtualMachine` custom resource on k3s, reconciled to Proxmox, with Argo CD syncing from Git). It is closer to how Crossplane or cloud control planes work, but much more work; only consider it after phase 11.

## 5. Technology choices and tradeoffs

| Area | Choice | Rejected | Accepted tradeoff |
|---|---|---|---|
| Virtualization | Proxmox VE 9 | OpenStack (too heavy for 1 node), vSphere (paid) | No true multi-tenant "cloud" API |
| File system | ext4 + LVM-thin | ZFS | No ZFS checksums or snapshots; RAM preserved |
| IaC | Terraform + Ansible | Pulumi, Crossplane | Two tools to master |
| Forge / CI | GitLab SaaS + local runner; GitHub push mirror for showcase | Self-hosted Forgejo; GitHub as main | External dependency, but the forge survives losing the lab |
| Kubernetes | k3s, 1 server + 2 agents, dedicated `vk8s` VNet | kubeadm, Talos; 3 servers with etcd | Control plane is a single point of failure; no hardware HA on one host anyway |
| GitOps for k8s | Argo CD (pull, polls Git) | Flux; push with `kubectl` from CI | Works with no public IP; CI never holds cluster deploy rights |
| App delivery CI | Jenkins in k3s (JCasC, pod agents, rootless BuildKit) for apps; GitLab CI stays for infrastructure | Jenkins everywhere; GitLab CI only | Two CI tools to run, but a clear infra vs app boundary |
| Monitoring | kube-prometheus-stack + Loki in k3s, VMs and host push to it | Separate `mon-01` VM; both | Monitoring dies with the cluster, covered by a dead man's switch |
| Secrets in Git | SOPS + age (GitOps repo) alongside Vault (machines, dynamic secrets) | Vault + External Secrets only | Rotation means re-encrypting; the age key must be kept offline |
| Self-service | Policy-driven GitOps with auto-merge | Human merge for every VM (v2); direct Proxmox API calls | Policy must be right: a gap in the rules is a gap in security |
| Object storage | Garage | MinIO (license, internship advice), Ceph (too heavy) | Replication 1 on a single node |
| Identity | Keycloak | Authelia (lighter), Authentik | ~2 GB RAM, more hardening |
| Secrets | HashiCorp Vault | SOPS + age, ansible-vault | One more critical service to run, back up and unseal |
| TLS | Public domain + wildcard via DNS-01 | Local CA only; HTTP-01 (needs an open port) | DNS API token is a sensitive secret |
| Backups | vzdump to HDD + encrypted offsite copy | Proxmox Backup Server | No deduplication; PBS possible if volume grows |
| Remote access | Tailscale (on the router or host) | Inbound VPN server; KVM over IP | No out-of-band console (see §9) |

## 6. Hardware

| Addition | Status | Unlocks |
|---|---|---|
| 1 TB HDD | Arriving in ~3 weeks | Backups on their own disk (phase 4b) |
| 512 GB SSD | Arriving in ~3 weeks | VM storage separate from the system disk |
| +32 GB RAM (64 GB) | Arriving in ~3 weeks | Security ops and LLM module alongside the core |
| KVM + ATX board + switch | **Not buying** | Mitigations in §9 instead |

## 7. Phased roadmap

Each phase ends with a verifiable **checkpoint** and an entry in `docs/journal.md`. Move to the next phase only after the checkpoint passes.

| Phase | Content | Checkpoint |
|---|---|---|
| **0. Prerequisites** | Revoke v1 secrets, `lab_admin` SSH key, GitLab repository + GitHub push mirror, password manager; restore `.gitlab-ci.yml` and `.gitignore` (missing from this folder); buy the domain | Clean `git log`, no secrets (`gitleaks detect`); mirror visible on GitHub |
| **1. Host** | [docs/phase-1-host.md](docs/phase-1-host.md): host IP reservation, repositories, admin account + 2FA, SSH, firewall, `lab` pool, IOMMU check | Host on its fixed IP; root SSH refused; firewall enabled |
| **2. Network** | docs/phase-2-network.md: IP forwarding, `sdn-lab.sh`, laptop static route, isolation tests with two throwaway containers | DHCP and Internet on test containers; isolation table matches expectations |
| **2b. Remote access** | docs/phase-2b-remote-access.md: Tailscale on the host as a subnet router for `10.20.0.0/16`, tag `lab`, access policy, firewall trusts the laptop's Tailscale address only | SSH and web UI work from a phone hotspot; another tailnet device is refused |
| **3. Images and bootstrap** | Templates, Proxmox tokens, single local apply (ADR-002); internal DNS (Unbound on `proxy-01`) for `lab.ahmedyassinehajjaji.dev` | Core VMs created, `ci-01` registered |
| **4. Config and CI/CD** | Ansible `baseline`, `runner`; GitOps pipeline; state split `infra/` + `clients/` | A change goes MR → plan → apply |
| **K1. Kubernetes** | k3s cluster (Terraform, Ansible `ssh_hardening` + `k3s` roles), Argo CD app of apps, Go API as a Helm chart over HTTPS (Traefik + cert-manager DNS-01). Details: docs/kubernetes-devsecops-track.md | 3 nodes Ready; Ansible second run `changed=0`; Git change applied by Argo CD; valid certificate; drain moves pods |
| **K2. Observability** | kube-prometheus-stack + Loki by Argo CD, dashboards in Git, VMs and host push via Alloy, Discord alerts, dead man's switch; `mon-01` retired | Each alert (node down, disk > 85%, CrashLoopBackOff) triggered on purpose and received on Discord |
| **K3. DevSecOps app pipeline** | Jenkins in k3s (JCasC), declarative Jenkinsfile: test, rootless BuildKit, Trivy gate on criticals, push, Git commit of the new tag for Argo CD; SOPS + age for secrets in Git | Planted critical CVE blocks the push; `main` push deploys with no human action; Jenkins cannot `kubectl` app namespaces |
| **4b. Backups** *(when the disks arrive)* | Install HDD + SSD + RAM; storages `backup` and `ssd2-lvm`; vzdump, config archive, offsite copy | Restore of one VM tested and timed |
| **5. Vault** *(after 4b)* | `vault-01`, GitLab OIDC → Vault JWT auth, secrets moved out of CI variables and `ansible-vault`, SSH CA | A CI job reads its secret with no stored token; SSH with a signed certificate |
| **6. Identity** | `id-01` Keycloak, realm `lab`, MFA for admins; OIDC on console, Grafana, Proxmox; wildcard certificate | Single sign-on across the three services |
| **7. Services and self-service v3** | Garage, namespaces as a service (D1), async API with Keycloak login, auto-merge flow | Compliant VM request running with no human action; oversized one waits for approval |
| **8. Secure supply chain** | CI gates in both GitLab CI and Jenkins: gitleaks, Semgrep + gosec, Trivy (deps, IaC, images), SBOM with Syft, Cosign signing; Kyverno only admits signed images; custom Caddy build scanned | A planted secret and a vulnerable dependency each fail the pipeline |
| **9. Policy as code** | Conftest rules on every plan (firewall group required, quotas, allowed images, scope check); policy tests in CI | A non-compliant request is rejected at plan time; policies have their own tests |
| **10. Security operations** | Threat model, Lynis / CIS benchmark, `kube-bench`, Wazuh, isolated honeypot, nmap scans, chaos game day (D5) | Hardening score before/after; one alert traced end to end |
| **11. Rebuild and showcase** | Destroy then fully rebuild from the repository and backups; English README with diagram, demo GIF, measured results on the GitHub mirror | Timed rebuild, runbooks up to date, public repo reviewed |

Order notes: phases 0–4 do not need the new hardware. **K1–K3 (added 2026-11-27) come right after phase 4**: they only need templates, Terraform and Ansible, they back the CV projects, and the cluster is rebuildable from Git, so it does not wait for backups (keep the age key offline from day one). Phase 4b can run in parallel as soon as the disks are installed. Monitoring moved out of phase 7 into K2; phase 7 adds namespaces as a service; phase 8 adds cosign signing in Jenkins and Kyverno admission; phase 10 adds a chaos game day; phase 11 includes a timed rebuild of the cluster. Vault (5) waits for backups (4b) because losing Vault means losing every secret. Phase 8 can start as soon as phase 4's pipeline works.

### 7.1 DevSecOps track: what each phase shows

| Skill a recruiter looks for | Where it is proven |
|---|---|
| Secrets management, workload identity | Phase 5: GitLab OIDC → Vault, SSH certificates |
| Identity and access management | Phase 6: Keycloak, MFA, group-based access |
| Platform engineering | Phase 7: self-service with guardrails, auto-merge, async API, namespaces as a service |
| Kubernetes and GitOps | Phase K1: k3s, Argo CD, Helm, cert-manager |
| Observability and SRE | Phase K2: kube-prometheus-stack, Loki, alert routing, SLOs and error budgets |
| CI/CD security | Phase K3: Jenkins, rootless BuildKit, Trivy gate, SOPS; phase 8: cosign + Kyverno |
| Shift-left security, supply chain | Phase 8: pipeline gates, SBOM, signed images |
| Policy as code | Phases 7 and 9: Conftest rules with tests |
| Hardening and detection | Phase 10: benchmark scores, Wazuh alerts |
| Reliability | Phases 4b and 11: restore and rebuild times |
| Communication | ADRs, threat model, README, journal |

### 7.2 Optional module: LLM inference

Not on the critical path; start it whenever you want, ideally after the RAM upgrade.

- **Prerequisites**: phase 1 (IOMMU checked) and phase 3 (templates, Terraform). Read the "no local display" risk in §9 first.
- **Content**: GPU passthrough to `llm-01`, vLLM with `--enable-prefix-caching`, TTFT benchmark (`llm/bench_ttft.py`). Then `llm-01` joins the K1 cluster as a tainted GPU node (NVIDIA device plugin), vLLM runs as a Deployment, and TTFT is shown in Grafana (differentiator D2); llm-d after that.
- **Checkpoint**: TTFT curve with and without cache.
- **DevSecOps angle**: the model server goes through the same pipeline gates (image scan, signing) as everything else.

## 8. Documentation to produce

| Document | Content | When |
|---|---|---|
| `docs/journal.md` | One entry per checkpoint | Every phase |
| ADR-011 to ADR-015 | Keycloak, Vault, domain and wildcard TLS, self-service v3 (auto-merge + state split), no KVM | Now (you write the first draft, then we compare) |
| ADR-016 to ADR-020 | k3s + Argo CD, Jenkins/GitLab CI split, single monitoring plane, SOPS alongside Vault, Kyverno + cosign | Phases K1–K3 and 8 |
| `docs/chaos-game-day.md` | Failure, alert that caught it, time to detect, time to recover | Phase 10 |
| `docs/runbooks/` (new) | Full rebuild, VM restore, Vault unseal and recovery, token rotation, GPU recovery boot | Phases 4b, 5, 11 and LLM module |
| `docs/ROADMAP.md` | Up-to-date status | Every phase |
| LaTeX report / PDF | Final version with real measurements | Phase 11 |

## 9. Risks

| Risk | Impact | Mitigation |
|---|---|---|
| Loss of the single SSD | Whole lab | HDD backups (4b) + offsite copy; no stateful service in use before 4b |
| Host unreachable after a network or kernel change (happened in July) | Lab stuck | Plug a monitor and keyboard before any such change; it is at home, so physical access is the fallback |
| **GPU passthrough with no iGPU and no KVM** | No local display after boot | The firmware and GRUB menu still show on the GPU before Linux binds it to VFIO, so add a **GRUB recovery entry without the VFIO options** and document it in a runbook. Only bind the GPU once phases 1–4 are stable |
| No remote power control | Cannot restart a frozen host from outside | BIOS "restore on AC power loss" + Wake-on-LAN (check that the B550 and the Beryl support it); Proxmox watchdog |
| Vault data or unseal keys lost | Every secret lost | Raft snapshots in backups; unseal keys offline in two places |
| Auto-merge abused or a policy gap | Unwanted VMs, resource exhaustion | Scope check, quotas in API and policy, client state separated from infra |
| RAM saturation (before the upgrade) | VMs killed | No security ops or LLM before 64 GB; memory alert |
| Secret committed by mistake | Compromise | `gitleaks` in CI, immediate revocation |
| GitLab SaaS dependency | No pipeline | Lab keeps running; degraded mode documented |
| Monitoring inside the cluster it watches | A dead cluster sends no alerts | Watchdog alert to an external heartbeat service |
| age private key lost or leaked | Secrets in Git unreadable, or readable by an attacker | Key offline in the password manager; on leak, new key, `sops updatekeys`, rotate every secret |
| Jenkins compromised | Malicious image built | Jenkins has no deploy rights (deploys by Git commit); Kyverno only admits images signed by the pipeline key |

## 10. Decisions and open questions

**Decided (2026-10-18)**

| Topic | Decision |
|---|---|
| Hardware | +1 TB HDD, +512 GB SSD, +32 GB RAM in ~3 weeks; no KVM, no ATX board, no switch |
| Motherboard | MSI MPG B550 GAMING PLUS (MS-7C56) |
| Identity | Keycloak |
| Secrets | HashiCorp Vault |
| Domain | `ahmedyassinehajjaji.dev` (bought) |
| Forge | GitLab main, GitHub push mirror for the showcase |
| Self-service | Redesign as policy-driven GitOps (§4.8) |
| Translation | Old French files stay as they are; new work in English |
| Offsite backup | Online bucket, free tier, only non-rebuildable data, encrypted with restic |

**Decided (2026-11-27, proposed by Claude, confirm or change)**

| Topic | Decision |
|---|---|
| CV projects | Added as phases K1–K3 after phase 4 (docs/kubernetes-devsecops-track.md) |
| CI | GitLab CI for infrastructure, Jenkins in k3s for application delivery |
| Monitoring | Single plane in k3s, `mon-01` retired, alerts on Discord instead of Telegram |
| Secrets in Git | SOPS + age for the GitOps repo; Vault keeps machine identity and dynamic secrets |
| Registry | GitLab Container Registry; Harbor as a stretch item |

**Still open**: none for now.
