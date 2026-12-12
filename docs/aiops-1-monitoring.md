# AIOps 1: The monitoring VM (mon-01)

Goal: give the lab eyes and a voice. One VM collects metrics and logs from the lab, shows them in Grafana, and sends alerts to Discord. This is the base the AIOps agent will read from later: an alert arrives, the agent queries the same metrics and logs, and a local LLM suggests a likely cause.

Same format as the phase guides: each step has a *Why*, a *Threat* and a *Think* question. Every file in [`monitoring/`](../monitoring/) is the version running on mon-01. Record each checkpoint in [journal.md](journal.md).

**Status (2026-12-12)**: steps 1 to 8 done. The stack runs on mon-01, the first incident drill passed, and its ports are restricted by the Proxmox firewall.

## How it works

```
                 mon-01 (10.20.3.11, vops)
 ┌────────────────────────────────────────────────────────┐
 │  node-exporter ──metrics──▶ Prometheus ──alerts──▶ Alertmanager ──▶ Discord #lab-alerts
 │                               │                                     │
 │  journald ─┐                  │ PromQL                              │
 │  docker  ──┴──▶ Alloy ──push──▶ Loki                                │
 │                               │ LogQL                               │
 │                               ▼                                     │
 │                            Grafana  (dashboards, Explore)           │
 └────────────────────────────────────────────────────────┘
```

| Service | Version | Role | Port |
|---|---|---|---|
| Prometheus | v3.17.0 | Scrapes and stores metrics, evaluates alert rules | 9090 |
| node-exporter | v1.13.1 | Exposes the VM's CPU, memory, disk and network metrics | 9100 |
| Grafana | 13.3.3 | Dashboards and Explore over both data sources | 3000 |
| Loki | 3.7.9 | Stores logs, indexed by labels only | 3100 |
| Alloy | v1.22.1 | Reads journald and container logs, pushes them to Loki | 12345 |
| Alertmanager | v0.35.1 | Groups, deduplicates and routes alerts to Discord | 9093 |

Every image is pinned to an exact version. `latest` would change under us on the next pull, and a rebuild would no longer match what was tested.

## 1. Create the VM from the template

> **Why**: monitoring gets its own VM on its own network (`vops`). If an application VM breaks or is compromised, the system that should report it keeps running.
> **Threat**: monitoring sees everything (metrics, logs, sometimes secrets in logs). Placed on an application network, it would be one more target next to the apps.
> **Think**: why a **full** clone here, when the Phase 3 test used a linked clone?

On the host, as root:

```bash
qm clone 9001 311 --name mon-01 --full --pool lab
qm set 311 --cores 2 --memory 4096 --onboot 1
qm set 311 --net0 virtio,bridge=vops,firewall=1
qm set 311 --ipconfig0 ip=10.20.3.11/24,gw=10.20.3.1 --nameserver 1.1.1.1
qm set 311 --ciuser ops --sshkeys <admin public key file>
qm resize 311 scsi0 40G
qm start 311
```

- **Full clone**: mon-01 is long-lived. A linked clone would depend on the template's disk forever, so the template could never be deleted or rebuilt.
- **Static IP**: Prometheus targets and Grafana links point at this address. A DHCP address could move.
- **Nameserver 1.1.1.1**: the SDN DHCP hands out 1.1.1.1 and pve1 does not answer DNS on the VNet gateways. A static cloud-init config needs it set explicitly.
- **2 cores, 4 GB, 40 GB**: enough for six small containers and 15 days of retention. Watch the `MemoryPressure` alert to know when it is not.

Check from the laptop: `ssh ops@10.20.3.11`, then `ip -br a`, `getent ahostsv4 deb.debian.org` and `df -h /`.

## 2. Install Docker from the official repository

> **Why**: Debian's `docker.io` package lags behind and has no `docker compose` v2 plugin. Docker's own repository ships both, signed.
> **Threat**: adding a repository means trusting its key for every future update. The key is pinned to this one repository with `Signed-By`, so it cannot sign packages for any other source.
> **Think**: what would happen if the Docker key were added to the global trusted keyring instead?

```bash
sudo -i
install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/debian/gpg -o /etc/apt/keyrings/docker.asc
chmod a+r /etc/apt/keyrings/docker.asc
cat > /etc/apt/sources.list.d/docker.sources <<EOF
Types: deb
URIs: https://download.docker.com/linux/debian
Suites: trixie
Components: stable
Signed-By: /etc/apt/keyrings/docker.asc
EOF
apt update
apt install docker-ce docker-ce-cli containerd.io docker-compose-plugin
docker run --rm hello-world
```

The `.sources` file is the deb822 format, the default on Debian 13. **Give it its own file name.** Writing it to `debian.sources` replaces the Debian repositories themselves (see Problems).

## 3. Prometheus and node-exporter

> **Why**: metrics answer "is it healthy, and since when?" with numbers. Prometheus pulls them (scrapes) on a fixed interval, so a target that stops answering is itself a signal: `up == 0`.
> **Threat**: node-exporter runs with the host's network and process namespace and reads the whole root filesystem (read-only). It is the most privileged container in the stack and must stay an official image at a pinned version.
> **Think**: Prometheus runs in a container but node-exporter uses the host network. How does Prometheus reach it? (Answer: `host.docker.internal`, mapped to the host gateway by `extra_hosts`.)

Files: [`compose.yml`](../monitoring/compose.yml) (services `prometheus` and `node-exporter`) and [`prometheus/prometheus.yml`](../monitoring/prometheus/prometheus.yml).

- `scrape_interval: 30s` is a tradeoff between detail and storage. 15 s is the common default. 30 s halves the samples and is enough for a lab.
- `instance: mon-01` replaces the technical address (`host.docker.internal:9100`) with a readable name. In Prometheus a series is identified by its labels, so this name is what dashboards and alerts show.
- `--storage.tsdb.retention.time=15d` caps disk use. Long-term storage is a later problem.

```bash
cd /opt/monitoring
docker compose config --quiet && echo VALID
docker compose up -d prometheus node-exporter
```

Check: `http://10.20.3.11:9090/targets` shows both jobs UP. The query `up` returns 1 for each.

## 4. Grafana

> **Why**: Prometheus answers queries, Grafana makes them readable. Data sources are **provisioned** from a file, not clicked in the UI, so a rebuilt Grafana comes back identical.
> **Threat**: the admin password. It lives in `.env` (mode 600, ignored by Git). The repository only has [`.env.example`](../monitoring/.env.example).
> **Think**: why give each data source a fixed `uid`?

Files: the `grafana` service in compose and [`datasources.yml`](../monitoring/grafana/provisioning/datasources/datasources.yml).

```bash
openssl rand -base64 24    # paste into .env as GF_SECURITY_ADMIN_PASSWORD
chmod 600 .env
docker compose up -d grafana
```

- A fixed `uid` keeps dashboard references and URLs stable. Without it, Grafana generates a random one at every fresh provisioning.
- Dashboard **1860 (Node Exporter Full)** imported from grafana.com, with the Prometheus data source and `instance = mon-01`.

## 5. Loki

> **Why**: metrics say *that* something is wrong, logs say *why*. Loki indexes only the labels, not the log text, so it stays small and cheap. The tradeoff: searching inside the text scans the chunks, so queries must first narrow down by labels.
> **Threat**: logs can contain secrets (tokens in URLs, passwords in stack traces). Loki has no authentication here (`auth_enabled: false`), so its port must not be reachable beyond the admin path (see Known limitations).
> **Think**: why is a high-cardinality label, like a request ID, the classic way to break Loki?

File: [`loki/loki.yml`](../monitoring/loki/loki.yml). Single-node mode: filesystem storage, in-memory ring, `tsdb` index with schema `v13`, and 15 days of retention (`360h`) enforced by the compactor.

```bash
docker compose up -d loki
curl -s localhost:3100/ready
```

Then in Grafana: Connections > Data sources > Loki > **Test** → "Data source successfully connected".

## 6. Alloy, the log shipper

> **Why**: Loki stores logs but never fetches them. Alloy reads two sources on mon-01 and pushes them: the **systemd journal** (sshd, sudo, cloud-init, the Docker daemon) and the **output of every container**. Promtail did this before and is deprecated. Alloy is its successor and can also collect metrics later.
> **Threat**: Alloy mounts `/var/run/docker.sock`. `:ro` only stops the socket file from being replaced. It does **not** make the Docker API read-only. Whoever controls Alloy can start a privileged container, which is root on the VM.
> **Think**: what would reading `/var/lib/docker/containers/*/*.log` instead of the API cost, and what would it gain?

File: [`alloy/config.alloy`](../monitoring/alloy/config.alloy).

- Alloy is a pipeline of named blocks wired with `forward_to`.
- Hidden labels (starting with `__`) are copied into real ones: the systemd unit becomes `unit`, the container name becomes `container` (the regex strips Docker's leading `/`).
- Only low-cardinality labels: `job`, `host`, `unit`, `container`.
- The `alloy-data` volume keeps Alloy's read positions, so a restart does not resend old logs.

```bash
docker compose up -d alloy
curl -s localhost:3100/loki/api/v1/label/job/values
```

Check: the Alloy UI at `http://10.20.3.11:12345` shows all six components Healthy. The API returns `["docker","systemd-journal"]`. In Grafana Explore, `{job="docker"}`, `{job="systemd-journal"}` and `{container="monitoring-grafana-1"}` all return lines.

## 7. Alert rules, Alertmanager and Discord

> **Why**: nobody watches dashboards all day. Prometheus evaluates **rules**. Alertmanager decides **who is told and how often**: it groups related alerts, removes duplicates and sends a "resolved" message when the problem ends.
> **Threat**: the Discord webhook URL is a credential. Anyone holding it can post in the server. It lives in `secrets/discord_webhook_url`, owned by uid 65534 (`nobody`, the user Alertmanager runs as) with mode 400, and is mounted read-only. Only the path appears in Git.
> **Think**: a longer `for:` means fewer false alarms. What does it cost?

Files: [`prometheus/rules/lab.yml`](../monitoring/prometheus/rules/lab.yml), [`alertmanager/alertmanager.yml`](../monitoring/alertmanager/alertmanager.yml), the `rule_files` and `alerting` blocks in `prometheus.yml`, and the `alertmanager` service in compose.

| Rule | Condition | `for` | Severity |
|---|---|---|---|
| `TargetDown` | `up == 0` | 2m | critical |
| `DiskAlmostFull` | less than 15% free (tmpfs and overlay excluded) | 10m | warning |
| `MemoryPressure` | less than 10% memory available | 10m | warning |

- `group_by: [alertname, instance]` turns five full disks on one host into one message.
- `group_wait: 30s`, `group_interval: 5m`, `repeat_interval: 4h`: first message after 30 s, updates at most every 5 minutes, a reminder every 4 hours while it still fires.
- Prometheus also scrapes Alertmanager, so a dead Alertmanager shows up as `TargetDown` in Prometheus.
- `--web.external-url` gives Prometheus its real address. Without it, the "Source" link in each alert points at the container ID and is dead.

Validate before starting, with the official checkers shipped inside the images:

```bash
docker compose config --quiet && echo VALID
docker run --rm -v ./prometheus:/etc/prometheus --entrypoint promtool prom/prometheus:v3.17.0 check config /etc/prometheus/prometheus.yml
docker run --rm -v ./alertmanager:/etc/alertmanager --entrypoint amtool prom/alertmanager:v0.35.1 check-config /etc/alertmanager/alertmanager.yml
docker compose up -d
```

Use `&&`, not `&`. With a single `&` the first command runs in the background and `VALID` prints whatever the result.

## 8. Restrict mon-01's ports with the Proxmox firewall

> **Why**: none of the web UIs has a password and Loki accepts any push. Without a firewall, any VM in any VNet could read every log, silence alerts or inject fake logs.
> **Threat**: Docker writes its own iptables rules for published ports, and they bypass ufw or nftables **inside** the VM. The Proxmox firewall filters **outside** the VM, on the host bridge, so nothing in the VM can get around it.
> **Think**: Prometheus listens on 9090, yet no lab VM ever needs to connect to it. Why? And why is 3100 the opposite?

The `sg-mon` group in [`host/cluster.home.fw`](../host/cluster.home.fw) was written in the plan and corrected here:

| Port | From | Why |
|---|---|---|
| 3100 (Loki) | `10.20.0.0/16` | Alloy on other lab VMs will **push** logs |
| 3000, 9090, 9093, 12345 | LAN and the laptop's Tailscale address | Web UIs, for the admin only |
| 9090 from the lab | removed | Prometheus **pulls** metrics, so the connection always starts from mon-01 |

`sg-admin` also gained the laptop's Tailscale address. The host's `management` set only covers the **host**. Security groups are what VMs use.

The VM's own firewall is turned on by [`host/mon-01.fw`](../host/mon-01.fw), installed as `/etc/pve/firewall/311.fw`. `firewall=1` on `net0` only plugs the VM into the firewall. Without this file the VM's rules stay off and everything is open.

```bash
cp /etc/pve/firewall/cluster.fw /root/cluster.fw.bak2    # on pve1, as root
nano /etc/pve/firewall/cluster.fw                         # new sg-mon, sg-admin with the laptop
nano /etc/pve/firewall/311.fw
pve-firewall compile > /dev/null && echo OK
pve-firewall restart
```

Test both directions, each from the right machine:

| From | 3000, 9090, 9093, 12345 | 3100 |
|---|---|---|
| pve1 (source `10.20.3.1`, acts like a lab VM) | time out | open |
| Laptop over Tailscale | open | time out |

### The Tailscale bypass

The first run from the laptop showed **3100 open**, although `311.fw` was correct. `tcpdump` on mon-01 showed the laptop's real Tailscale address as the source, so no NAT was involved. The cause was on the host:

```
-A FORWARD -j ts-forward
-A FORWARD -j PVEFW-FORWARD
-A ts-forward -i tailscale0 -j MARK --set-xmark 0x40000/0xff0000
-A ts-forward -m mark --mark 0x40000/0xff0000 -j ACCEPT
```

Tailscale puts its own chain **first** and accepts every packet that arrives on `tailscale0`. An ACCEPT ends the evaluation, so the Proxmox VM firewall never saw Tailscale traffic. `ts-input` did the same for the host itself (`-i tailscale0 -j ACCEPT`).

Fix: `tailscale set --netfilter-mode=off`. Tailscale stops writing iptables rules and the Proxmox firewall becomes the only packet filter. The Tailscale access policy still applies, because `tailscaled` enforces it itself. What is lost: Tailscale's anti-spoofing rule for `100.64.0.0/10`, which nothing on this LAN uses. Rejected alternatives: our own rule above `ts-forward` (Tailscale rewrites its chains on restart) and port rules in the Tailscale policy only (a single layer, useless for LAN and VNet traffic).

After the fix, the table above held from the laptop, `ssh pve1-ts` and the Proxmox web UI still worked over Tailscale, and the Phase 2b negative tests (111 and 3128 on the host's Tailscale address) still timed out. The [Phase 2b guide](phase-2b-remote-access.md) now includes the flag.

## Results

- 3 Prometheus targets UP: `prometheus`, `node`, `alertmanager`. Three rules loaded, all inactive.
- Loki receives `docker` and `systemd-journal` streams. The Grafana crash loop of step 4 is visible after the fact as red bars in Explore, which is exactly the kind of evidence the AIOps agent will read.
- **Incident drill 1**: `docker compose stop node-exporter`. `TargetDown` went pending, then firing after 2 minutes. Discord received `[FIRING:1] TargetDown mon-01 (node critical)` at 18:37. After `docker compose start node-exporter`, `[RESOLVED]` arrived at 18:42, five minutes later, which is the `group_interval`.

## Problems met

| Symptom | Cause | Fix |
|---|---|---|
| `apt` could no longer find `nftables`, `git` or `pigz` | The Docker repository was written into `/etc/apt/sources.list.d/debian.sources`, replacing the Debian repositories | Moved it to `docker.sources` and rewrote `debian.sources` (trixie, trixie-updates, trixie-security) |
| `service grafana refers to undefined volume grafana_data` | Volume declared as `grafana-data`, used as `grafana_data` | Same name in both places. `docker compose config --quiet` catches it before starting |
| Grafana restart loop, `Datasource provisioning error: data source not found` | First start without `apiVersion: 1`, so Prometheus was stored without the fixed uid. The fixed file then pointed at a uid that did not exist | One-off `deleteDatasources` block, start, then remove the block |
| Loki page in Grafana: "Data source not found" | Browser tab still on the old uid's URL | Reload the list. The page is now `/datasources/edit/loki` for good |
| `mapping key "image" already defined` | `alloy:` indented at the level of Loki's settings, so YAML read it as part of `loki` | Same column as the other services |
| `promtool`: `could not find expected ':'` | The `targets` list wrapped onto its own line | One line: `- targets: ["alertmanager:9093"]` |
| Edited `/etc/prometheus/prometheus.yml` on the VM, nothing changed | That path exists only inside the container. On the VM the file is `/opt/monitoring/prometheus/prometheus.yml` | Edit the bind-mounted file on the host side |
| Laptop reached Loki's 3100 although `311.fw` dropped it | Tailscale's `ts-forward` chain accepts all `tailscale0` traffic before `PVEFW-FORWARD` | `tailscale set --netfilter-mode=off` (step 8) |

## Known limitations

- **No TLS and no auth** on Prometheus, Loki, Alertmanager and Alloy. Acceptable on an isolated lab network, not beyond it.
- **Docker socket** mounted in Alloy (see step 6).
- **Created with `qm`, not Terraform.** It will be imported into Terraform state in Phase 3 (`terraform import`).
- **Temporary by design.** In phase K2 this stack moves into k3s (kube-prometheus-stack) and mon-01 is retired. See [ADR-011](adr/011-monitoring-vm-before-kubernetes.md).

## Exit criteria

- [x] mon-01 created from template 9001 on `vops`, static IP, starts at boot
- [x] Docker CE from the signed official repository
- [x] All six services pinned, running, restart `unless-stopped`
- [x] Grafana data sources provisioned from Git with fixed uids, admin password outside Git
- [x] Logs from journald and every container searchable in Grafana
- [x] Alert fired and resolved in Discord during a real drill
- [x] Ports restricted with `sg-mon`, tested from a lab address and from the laptop
