# Datacenter firewall, line by line

File: `host/cluster.home.fw` (installed on the host as `/etc/pve/firewall/cluster.fw`).
Related: Phase 1, step 6 in [phase-1-host.md](phase-1-host.md). Design reasoning in [network-design.md](network-design.md).

## 0. How to read the file

- The file is divided into **sections** written in square brackets: `[OPTIONS]`, `[IPSET ...]`, `[RULES]`, `[group ...]`.
- A rule line has the shape: `DIRECTION ACTION options  # comment`
  - `IN` / `OUT`: traffic coming in to, or going out of, the thing being protected.
  - `ACCEPT` / `DROP` / `REJECT`: allow, silently discard, or discard with an error back.
  - Options narrow the match: `-source` (who sends), `-p` (protocol), `-dport` (destination port), `-i` (network interface it arrives on).
- Anything after `#` is a comment for humans.
- Rules are checked from top to bottom. The first match wins. If nothing matches, the **default policy** decides.
- Each rule describes **one allowed thing**. Everything not listed falls to the default (`DROP`).

## 1. `[OPTIONS]`

| Line | Meaning | Why |
|---|---|---|
| `enable: 1` | Turns the datacenter firewall on (the host's own firewall is on by default, so this activates it) | Without this the file is ignored |
| `policy_in: DROP` | Default for traffic **coming in to the host**: discard | *Default deny*: you list what is allowed, instead of trying to list everything dangerous |
| `policy_out: ACCEPT` | Default for traffic **leaving the host**: allow | The host needs to reach package repositories, DNS, GitLab, Tailscale later. Locking outbound down is possible but costs a lot of upkeep for a lab |

## 2. `[IPSET management]`

```
[IPSET management]
192.168.8.0/24
```

An **IP set** is a named list of addresses. The name `management` is special: Proxmox automatically lets these addresses reach the host's management services:

- the web interface (port 8006)
- SSH (port 22)
- the console proxy ports used by the web UI

That is why there are no separate rules for ports 22 and 8006 for your laptop. Without this block, Proxmox would guess your local network and use that. Writing it explicitly means *you* decide who may administer the host. Here: any device on the router's LAN `192.168.8.0/24`.

> Think: this is wider than "just my laptop". If you later gave your laptop a reserved address (say `192.168.8.20`), what would you change here to narrow admin access to that one address, and what would you gain?

## 3. `[RULES]`: rules for the host itself

| Rule | Meaning | Why it exists |
|---|---|---|
| `IN ACCEPT -source 10.20.3.10 -p tcp -dport 8006` | The CI runner VM (`ci-01`) may reach the Proxmox API | Terraform, run by the pipeline, talks to the API on port 8006 |
| `IN ACCEPT -source 10.20.1.10 -p tcp -dport 8006` | The API VM (`api-01`) may reach the Proxmox API | It reads VM status with a read-only token |
| `IN ACCEPT -source 192.168.8.0/24 -p icmp` | Devices on the LAN may ping the host | Easy connectivity check. ICMP also carries useful error messages, so blocking it entirely causes odd problems |
| `IN ACCEPT -i vpub -p udp -dport 67` (and `vapp`, `vdata`, `vops`, `vllm`) | The host may receive DHCP requests from VMs on that virtual network | The host runs the DHCP server for each network (dnsmasq). Without these five rules, VMs on those networks would never get an address |

Only two VM IPs are allowed to talk to the API. A compromised VM on another network cannot even try to log in to Proxmox.

## 4. `[group ...]`: security groups for VMs

A **security group** is a reusable set of rules that has a name. Defining it here does nothing by itself. A rule set only applies to a VM when that VM is attached to the group, which Terraform does when it creates the VM (per-VM firewall enabled, group named in the config). This is the reason groups are defined centrally: one reviewed definition, applied the same way to every VM that needs it.

| Group | Rules | Which VM(s) use it | What it permits and why |
|---|---|---|---|
| `sg-admin` | SSH (22) and ping from `192.168.8.0/24` and from the laptop's Tailscale address | All VMs | Administration only from your LAN or your own laptop |
| `sg-proxy` | TCP 443 from anywhere | `proxy-01` | The web console. "Anywhere" means any source that can reach it. At home that is just your LAN, since the lab has no public IP |
| `sg-api` | TCP 8080 only from `10.20.0.10` | `api-01` | Only the proxy can call the API, not other VMs |
| `sg-s3` | TCP 3900 from `10.20.1.0/24` and from your LAN | `s3-01` | Garage's S3 port, for the app network and for you |
| `sg-mon` | TCP 3100 from `10.20.0.0/16`. TCP 3000, 9090, 9093 and 12345 from your LAN and the laptop's Tailscale address | `mon-01` | Lab VMs push logs to Loki. Prometheus *pulls* metrics, so no VM ever needs to connect to it. The web UIs (Grafana, Prometheus, Alertmanager, Alloy) are for you only |
| `sg-llm` | TCP 8000 from your LAN and from `10.20.1.0/24` | `llm-01` (optional module) | The model server's API |
| `sg-sec` | TCP 1514–1515 from `10.20.0.0/16`. TCP 443 from your LAN | `sec-01` (Wazuh) | Agents report in on 1514–1515. The dashboard is for you |
| `sg-honeypot` | TCP 2222 from anywhere | `hp-01` | The fake SSH service is meant to be reachable. It must never be exposed on the shared flat's Internet connection |

`10.20.0.0/16` covers all five lab networks (`10.20.0.x` to `10.20.4.x`).

## 5. What is *not* in the file, and what happens to it

- **Everything not listed is dropped** for the host (`policy_in: DROP`).
- **VM-to-VM traffic** is decided by each VM's own firewall (and its own default policy), not by the host rules above. This is why isolation between networks must be tested, not assumed (Phase 2).
- **Nothing here allows access from the Internet**. There is no public IP, and no rule opens one.
- Rules from the original `cluster.fw` that were removed for home: the WireGuard port (51820), the ACME HTTP challenge (port 80), and the VPN admin range `10.99.0.0/24`. You do not run those at home.

## 6. Applying it without locking yourself out

1. Look at what is there first: `cat /etc/pve/firewall/cluster.fw` (the file may not exist yet).
2. Create or replace it: `nano /etc/pve/firewall/cluster.fw`, paste the contents of `host/cluster.home.fw` (in the browser shell, paste with Ctrl+Shift+V), save with Ctrl+O then Enter, exit with Ctrl+X.
3. Check it compiles: `pve-firewall compile > /dev/null && echo OK`.
4. **Optional safety net (recommended)**: before the firewall is enabled, schedule an automatic switch-off in 5 minutes. If you lock yourself out, it undoes itself:
   ```
   systemd-run --on-active=300 --unit=fw-rollback \
     sed -i 's/^enable: 1/enable: 0/' /etc/pve/firewall/cluster.fw
   ```
5. Make sure the file says `enable: 1`, wait a few seconds, then check you can still use the web page and SSH from a **second** browser tab or terminal.
6. If everything works, cancel the safety net: `systemctl stop fw-rollback.timer`.
7. If you are locked out, use the monitor and keyboard on the PC: `pve-firewall stop`, fix the file, then `pve-firewall start`.

## 7. Think

1. `policy_out` is `ACCEPT`. If an attacker got a shell on the host, what could they still do? What would blocking outbound traffic cost you in daily use?
2. `sg-proxy` allows port 443 from *anywhere*, while `sg-api` allows only one address. Why is that the right way round?
3. Why is it safer that the CI runner may reach port 8006 but cannot SSH to the host?
