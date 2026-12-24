# AIOps 2: Energy and carbon monitoring

Goal: know how many watts the lab draws, which VM uses them, and what that means in grams of CO2e. This uses the same Prometheus and Grafana stack as [AIOps 1](aiops-1-monitoring.md). A new exporter runs on the Proxmox host. Recording rules turn its raw counters into watts, kWh and gCO2e, and a dashboard provisioned from Git shows them.

Same format as the other guides: each step has a *Why*, a *Threat* and a *Think* question. Record each checkpoint in [journal.md](journal.md).

**Status (2026-12-24)**: written and tested off the lab (see [Tested so far](#tested-so-far)). Not yet deployed on pve1.

## How it works

```
 pve1 (bare metal, Ryzen 7 5800X3D)                         mon-01 (10.20.3.11)
 ┌──────────────────────────────────────┐                  ┌───────────────────────────────────────┐
 │ CPU RAPL counter (energy_uj, µJ)     │                  │ Prometheus                            │
 │        │                             │   scrape 30 s    │   metric_relabel: keep power, VM name │
 │        ▼                             │◀─────────────────│   rules/energy.yml:                   │
 │ Scaphandre  10.20.3.1:8080           │  vops, port 8080 │     W  → wall W estimate → gCO2e/h    │
 │   host power + power per process     │                  │        │                              │
 │   (kvm -id 311 -name mon-01 ...)     │                  │        ▼                              │
 └──────────────────────────────────────┘                  │ Grafana: "Lab energy and carbon"      │
                                                           └───────────────────────────────────────┘
```

| Piece | Where | File |
|---|---|---|
| Scaphandre 1.0.2, systemd unit | pve1 | [`ansible/roles/scaphandre/`](../ansible/roles/scaphandre/) |
| Host firewall rule, mon-01 to 8080 | pve1 | [`host/cluster.home.fw`](../host/cluster.home.fw) |
| Scrape job and relabeling | mon-01 | [`monitoring/prometheus/prometheus.yml`](../monitoring/prometheus/prometheus.yml) |
| Recording rules and their tests | mon-01 | [`rules/energy.yml`](../monitoring/prometheus/rules/energy.yml), [`tests/energy_test.yml`](../monitoring/prometheus/tests/energy_test.yml) |
| Dashboard | mon-01 | [`grafana/dashboards/energy.json`](../monitoring/grafana/dashboards/energy.json) |
| Playbook that deploys all of it | laptop | [`ansible/energy.yml`](../ansible/energy.yml) |

## The method in one formula

The Green Software Foundation's **Software Carbon Intensity** (SCI, published as ISO/IEC 21031:2024) is the usual frame for this work:

```
SCI = (E × I + M) per R
```

- **E**: energy used, in kWh. This guide measures it (steps 1 to 5).
- **I**: carbon intensity of the electricity, in gCO2e/kWh. Step 7.
- **M**: embodied emissions, from manufacturing the hardware, shared out over its lifetime. Not covered yet (see [Next steps](#next-steps)).
- **R**: the functional unit, such as per VM, per request or per user. The per-VM panels are a first R.

Keep this formula in mind. Every limitation below is a weak spot in one of its letters.

## 0. Choose the exporter: Scaphandre or Kepler

> **Why**: an exporter can only report what the hardware lets it read. The real question is which tool reads the counter best on *this* machine: one Proxmox host, no Kubernetes yet.
> **Threat**: an energy exporter reads `/proc` for every process and a root-only kernel counter. Whichever tool wins runs with more privilege than anything else on the host.
> **Think**: if both tools read the same RAPL counter, where can they still disagree?

Both tools read the same source, the CPU's **RAPL** energy counter, then split it between processes in proportion to their CPU time. They differ in everything around that.

| | Scaphandre | Kepler |
|---|---|---|
| Built for | Any Linux host, bare metal or hypervisor | Kubernetes (Helm chart, DaemonSet). Recommended production path: the Kepler Operator |
| Language, install | Rust, single binary, `.deb` on GitHub releases | Go, container image. Outside Kubernetes: build from source or Docker Compose (dev) |
| Latest release (2026-12) | v1.0.3, July 2026 (source only). Last `.deb`: v1.0.2. RHEL and Windows packaging dropped | v0.14.3, December 2026. Very active, CNCF Sandbox |
| Per-VM power on Proxmox | Per process. The VM name has to be taken from the command line (step 4) | Native `kepler_vm_cpu_watts{vm_name}`. v0.14.0 parses QEMU's `-name` |
| GPU | No | Experimental (NVIDIA through DCGM) |
| Idle vs active split | No | Yes (`*_active_*` and `*_idle_*` metrics) |
| Privileges | Root (RAPL is root-only) | Root, or `SYS_PTRACE` in a privileged pod |
| Fits this lab | Now, on the Proxmox host | Phase K1 and K2, inside k3s |

**Decision: Scaphandre on the host now, Kepler later inside k3s.** Kepler is the better tool on paper and it is the one cloud-native teams use. But on a Proxmox host without Kubernetes it would mean installing a container runtime on the hypervisor or building Go from source on it. The Proxmox documentation recommends running Docker inside a VM, not on the host: Docker writes its own iptables rules (and sets the FORWARD policy to DROP), which collides with the Proxmox firewall and VM networking. That is the same class of problem as the Tailscale bypass in AIOps 1 step 8. Scaphandre is one binary and one systemd unit. The full reasoning is in [ADR-012](adr/012-scaphandre-on-the-host.md).

The design keeps the choice cheap to reverse: dashboards and alerts use only the `lab:*` recording rules, never the `scaph_*` names. Switching to Kepler, or to a smart plug, means changing five lines in `energy.yml`.

## 1. Check that the host has a RAPL counter

> **Why**: RAPL (Running Average Power Limit) is a counter inside the CPU that adds up the energy used by the package, in microjoules. Without it there is nothing to measure. A VM never has one: the hypervisor does not pass it through.
> **Threat**: after the PLATYPUS attack (CVE-2020-8694), Linux made `energy_uj` readable by root only. A counter that updates every millisecond leaks information about what the CPU is computing, for example AES key bits. Do not `chmod` it to make it readable for everyone.
> **Think**: the counter is called `intel-rapl` on an AMD CPU. Why is that only a naming issue?

On pve1, as root:

```bash
ls /sys/class/powercap/
cat /sys/class/powercap/intel-rapl:0/name                 # package-0
cat /sys/class/powercap/intel-rapl:0/energy_uj; sleep 10; cat /sys/class/powercap/intel-rapl:0/energy_uj
```

The difference between the two readings divided by 10 000 000 gives the mean watts over the 10 seconds.

- AMD Zen exposes RAPL through the same powercap framework since kernel 5.11 (pve1 runs 7.0). The drivers keep their historical `intel_rapl_*` names.
- On Zen 3 expect two domains: `package-0` (the whole socket) and `core`. There is **no `dram`** and **no `psys`** (whole platform). So RAPL covers the CPU only.
- AMD's RAPL value is computed by the CPU's power management firmware, not measured with a shunt resistor. It follows real power closely but it is still a model. Step 6 calibrates it.

## 2. Open port 8080 on the host for mon-01 only

> **Why**: Prometheus pulls. mon-01 connects to pve1's address on `vops`, `10.20.3.1`, which is the VNet gateway and therefore the host itself. The host firewall's input policy is DROP, so the rule must exist before the first scrape.
> **Threat**: Scaphandre has no authentication and exposes process names and command lines. Anyone who can reach it learns which VMs run and what the host is doing.
> **Think**: Scaphandre listens only on `10.20.3.1`, the systemd unit allows only mon-01, and the Proxmox firewall allows only mon-01. Why keep three layers that seem to say the same thing?

The rule is in both [`cluster.home.fw`](../host/cluster.home.fw) and [`cluster.fw`](../host/cluster.fw):

```
IN ACCEPT -source 10.20.3.11 -p tcp -dport 8080 # mon-01 -> Scaphandre power metrics (AIOps 2)
```

Install it by hand, the same way as before. Firewall changes stay a manual step with a backup, because a wrong rule can lock you out of the host:

```bash
cp /etc/pve/firewall/cluster.fw /root/cluster.fw.bak3
nano /etc/pve/firewall/cluster.fw      # add the line under the api-01 rule
pve-firewall compile > /dev/null && echo OK
pve-firewall restart
```

The three layers answer three different failures: a typo in the firewall file, a future change of the listen address, a new VM given mon-01's old IP. Each layer covers a mistake in another one. That is defense in depth.

## 3. Install Scaphandre with Ansible

> **Why**: until now every change to the host was typed by hand and written down. This is the first Ansible role in the repository. The playbook is the documentation: run it again and you get the same host.
> **Threat**: a downloaded binary that will run as root. The role pins the version and the **SHA-256** of the package, so a different file (a compromised release, a proxy, a typo in the URL) stops the run.
> **Think**: the checksum was recorded on the day the role was written. What does it prove, and what does it not prove?

Files: [`ansible/`](../ansible/). The inventory uses the SSH aliases from `~/.ssh/config` (`pve1`, phase 1 step 5), so no user name or key path is in Git.

From the laptop, in `ansible/`:

```bash
python3 -m pip install --user ansible-core     # 2.18 or newer
ansible-playbook energy.yml --limit pve1 --check --diff -K    # dry run, -K asks for your sudo password
ansible-playbook energy.yml --limit pve1 -K
```

What the role does, in order:

1. Writes `intel_rapl_common` and `intel_rapl_msr` to `/etc/modules-load.d/rapl.conf` and loads them.
2. **Asserts** that `intel-rapl:0/energy_uj` exists. On a VM or an unsupported CPU it stops with a clear message instead of installing a service that reports nothing.
3. Downloads `scaphandre_v1.0.2-deb12_amd64.deb`, checks its SHA-256 and installs it.
4. Installs a hardened systemd unit, enables it and starts it.
5. Fetches `/metrics` and checks that `scaph_host_power_microwatts` is there.

**Why 1.0.2 and not 1.0.3**: 1.0.3 ships only source code. Building it on pve1 would install a whole Rust toolchain on the hypervisor, which is a much larger attack surface than one binary.

**Found while writing the role**: the 1.0.2 `.deb` says `Version: 0.5.0-1` in its metadata, but the binary inside reports `scaphandre 1.0.2`. So `dpkg -l` and any scanner that reads package metadata see the wrong version. That is a small supply chain lesson: inventory tools trust what packages claim about themselves.

**The unit runs as root, but with almost nothing else** ([template](../ansible/roles/scaphandre/templates/scaphandre.service.j2)):

| Setting | Effect |
|---|---|
| `CapabilityBoundingSet=CAP_DAC_READ_SEARCH CAP_SYS_PTRACE` | Root without its other capabilities. It can read `/proc/<pid>` of other processes and nothing more |
| `ProtectSystem=strict`, `ProtectHome=yes`, `PrivateTmp=yes` | The whole filesystem is read-only, `/home` is invisible |
| `NoNewPrivileges`, `RestrictSUIDSGID`, `MemoryDenyWriteExecute` | Blocks the usual ways to escalate or inject code |
| `IPAddressDeny=any` + `IPAddressAllow=` | systemd filters the unit's traffic with eBPF. Only mon-01, pve1 itself and localhost get an answer |
| `MemoryMax=256M`, `CPUQuota=20%` | The exporter can never starve the VMs it measures |

The rejected alternative is a dedicated user with a `tmpfiles.d` rule giving its group read access to `energy_uj`. It avoids root, but it reopens the PLATYPUS side channel to that group, and reading the `/proc` of root processes (every `kvm`) still needs `CAP_SYS_PTRACE`. That means more moving parts for little gain.

Check on pve1: `systemd-analyze security scaphandre` (lower is better) and `curl -s 10.20.3.1:8080/metrics | grep scaph_host_power`.

## 4. Scrape it, and keep only what is useful

> **Why**: Scaphandre exports one power series **per process**. A Proxmox host runs hundreds of processes, and each PID change creates a new series. That is a cardinality problem: Prometheus memory grows with the number of series, not with the number of samples.
> **Threat**: the `cmdline` label stores full command lines. They can contain secrets passed as arguments. Once a secret is in Prometheus it stays there for the whole 15-day retention.
> **Think**: step 3 below drops the power of every non-VM process. Why is that energy not lost?

The `scaphandre` job in [`prometheus.yml`](../monitoring/prometheus/prometheus.yml) uses `metric_relabel_configs`. These run **after** the scrape and **before** storage:

1. `keep` only the power metrics (host, socket, per process). Memory, disk and load are already covered by node-exporter.
2. Take the VM id and name out of the command line. Proxmox starts each VM as `/usr/bin/kvm -id 311 -name mon-01,debug-threads=on ...`. Scaphandre glues the arguments together **without spaces** (read in its source, `get_process_cmdline`), so the label really looks like `/usr/bin/kvm-id311-namemon-01,debug-threads=on...`. The regex `\S*kvm-id(\d+)-name([^,]+),.*` gives `vmid="311"` and `vm="mon-01"`.
3. `drop` every per-process series without a `vmid`.
4. `labeldrop` `cmdline`, `pid` and `exe`. The series identity becomes `{vmid, vm}`, and it stays the same when the VM restarts with a new PID.

Why not Scaphandre's own `--qemu` flag? It looks for libvirt's `guest=` argument, and Proxmox does not use libvirt. On pve1 it would label nothing.

Answer to the *Think*: the non-VM processes are still counted in `scaph_host_power_microwatts`. The rule `lab:hypervisor_overhead_cpu_power_watts` gets them back as host total minus VMs.

Check in Prometheus: `count({job="scaphandre"})` should be a handful of series (host, socket, one per running VM), not hundreds.

## 5. From microwatts to grams: the recording rules

> **Why**: a recording rule computes a query every 30 s and stores the result as a new series. Dashboards become cheap, and the unit conversions live in one reviewed file instead of in every panel.
> **Threat**: a wrong constant looks exactly like a right one on a dashboard. Nobody notices that a factor is off by 1000. That is why the rules have unit tests.
> **Think**: why is `avg_over_time(W[24h]) × 24 / 1000` a safer way to get kWh than adding up samples?

File: [`rules/energy.yml`](../monitoring/prometheus/rules/energy.yml). The unit chain:

```
µW ÷ 1e6 = W        W ÷ 1000 = kW        kW × gCO2e/kWh = gCO2e per hour
```

| Series | Meaning | Type |
|---|---|---|
| `lab:host_cpu_power_watts` | CPU package power from RAPL | measured |
| `lab:vm_cpu_power_watts{vm}` | The share of it used by each VM, by CPU time | measured, then allocated |
| `lab:hypervisor_overhead_cpu_power_watts` | Host minus VMs: pmxcfs, pvestatd, firewall, Scaphandre | derived |
| `lab:host_wall_power_estimate_watts` | (CPU + 30 W) ÷ 0.85 | **estimate** (step 6) |
| `lab:grid_carbon_intensity_gco2e_per_kwh{source}` | Three published factors for France | constant (step 7) |
| `lab:host_carbon_gco2e_per_hour{source}` | Wall power × each factor | estimate |
| `lab:vm_cpu_carbon_gco2e_per_hour{vm}` | VM CPU power × the ADEME factor | estimate |

Two PromQL details worth understanding:

- **`on () group_right (instance)`**: the host power has one series and the factor has three (one per source). `on ()` matches on no label, and `group_right` says the right side is the "many" side and keeps its labels. The result is one carbon series per source.
- **The per-VM carbon rule uses only the ADEME factor.** Several VMs times several sources would be *many-to-many*, which PromQL refuses. The dashboard computes it for whichever source you pick.

The tests in [`tests/energy_test.yml`](../monitoring/prometheus/tests/energy_test.yml) feed made-up series (host at 40 W, two VMs at 12 W and 3 W) and check every result by hand: overhead 25 W, wall 82.35 W, 4.274 g/h with ADEME. Run them before every change:

```bash
cd monitoring/prometheus/tests
docker run --rm -v "$PWD/..":/etc/prometheus -w /etc/prometheus/tests --entrypoint promtool prom/prometheus:v3.17.0 test rules energy_test.yml
```

The playbook runs the same check on mon-01 and stops before restarting Prometheus if it fails.

*Think* answer: a mean over a window still gives the right result when a few scrapes are missed. A sum of samples would count less energy for every missed scrape.

## 6. RAPL is not the wall socket: estimate, then calibrate

> **Why**: RAPL covers the CPU package only. The motherboard, RAM, NVMe SSD, the RTX 4060 at idle, the fans and the power supply's own losses are invisible to it. On a desktop PC they are a large share of the bill.
> **Threat**: not a security threat here, an integrity one. A number labeled "measured" that is actually a guess misleads everyone downstream. The dashboard keeps "measured" and "estimate" apart on purpose.
> **Think**: the PSU efficiency changes with load. Why does a single constant get worse at idle?

The estimate is `(CPU package + 30 W) / 0.85`:

- **30 W** for the rest of the system at low load. This is a guess for this build, not a measured value.
- **0.85** PSU efficiency. Power supplies are least efficient at low load, which is where this lab spends most of its time.

Calibrate it with a **smart plug that measures power** (many models expose a local HTTP API that Prometheus can scrape or that an exporter can read):

1. Note the plug's watts and `lab:host_cpu_power_watts` at idle (no VM running) and at load (`stress-ng --cpu 8` in a VM for 5 minutes).
2. Two points give a line: `wall = a × cpu + b`. Replace `30` and `0.85` in `energy.yml` with `b` and `1/a`.
3. Write the measured values in the journal and update the test file with them.

Later the plug can replace the estimate entirely: add its exporter, and point `lab:host_wall_power_estimate_watts` at it. Nothing else changes.

## 7. Choosing the carbon factor

> **Why**: one kWh in France has no single carbon value. The factor depends on what you count: only the chimneys, or also building the plants and mining the uranium, and whether you include grid losses. On the same watts the published factors differ by **2.6 times**.
> **Threat**: picking the factor that gives the nicest number is greenwashing, even when every factor is "official". Always say which one you used and why.
> **Think**: an ADEME factor averaged over 2021 to 2024 and a live hourly value answer different questions. Which one fits a yearly report, and which one helps decide when to run a batch job?

| `source` | gCO2e/kWh | Scope | Reference |
|---|---|---|---|
| `ademe_2024` (default) | 51.9 | Life cycle, **consumption**, averaged over 2021 to 2024, includes upstream and grid losses | ADEME Base Empreinte, average French mix |
| `rte_2025_lca` | 29.0 | Life cycle of French **production** in 2025 | RTE Bilan électrique 2025 |
| `rte_2025_direct` | 19.6 | **Direct** combustion only, production 2025 | RTE Bilan électrique 2025 |

The default is ADEME because it is the factor that French regulatory carbon reports (BEGES) require, and it counts what a consumer actually draws from the grid, including losses. The two RTE values are kept so the dashboard can show how much the choice matters. Pick the source with the **Grid factor** menu at the top of the dashboard.

For context, France's grid is among the least carbon-intensive in Europe because of nuclear and hydro power. The same server on a coal-heavy grid would emit more than ten times as much. This is why the location of a data center matters so much when people talk about cloud carbon.

## 8. The dashboard

> **Why**: the dashboard is a JSON file in Git, provisioned at start. Grafana refuses edits in the UI (`allowUiUpdates: false`), so what you see is always what is in the repository.
> **Threat**: none new. It reads the same Prometheus data source as before, behind the same `sg-mon` rules.
> **Think**: the "Projected per year" tile multiplies the last 24 hours by 365. When does that projection lie?

Files: [`provisioning/dashboards/dashboards.yml`](../monitoring/grafana/provisioning/dashboards/dashboards.yml) (where to look) and [`dashboards/energy.json`](../monitoring/grafana/dashboards/energy.json) (the dashboard). Compose mounts the folder at `/etc/grafana/dashboards`. Grafana → Dashboards → Lab → **Lab energy and carbon**.

| Row | Panels |
|---|---|
| Now | CPU power (measured), wall power (estimate), carbon rate, energy and carbon over 24 h, yearly projection |
| Power | CPU vs wall over time. CPU power stacked by VM plus host overhead: the areas add up to the measured package power |
| Carbon | The same host with all three factors. CPU carbon by VM for the chosen factor. Energy per day for 7 days. The factor table |

Deploy to mon-01 from the laptop, in `ansible/`:

```bash
ansible-playbook energy.yml --limit mon-01 --check --diff -K
ansible-playbook energy.yml --limit mon-01 -K
```

The role copies only what Git owns (`prometheus/`, `grafana/`, `compose.yml`). `.env` and `secrets/` on mon-01 are never touched. It validates the config and runs the rule tests with `promtool` **before** any restart. A broken rule never reaches the running Prometheus.

## Allocation: who owns the idle watts?

This is the core question of carbon accounting for shared infrastructure, and the dashboard makes one choice explicit. Scaphandre splits the **CPU package power** by **CPU time**. A VM that does nothing gets almost nothing. The host's own processes, the idle floor of the CPU and the whole "rest of the PC" from step 6 are **not** given to any VM.

Other common allocation keys, each defensible:

| Key | A VM's share | Good for | Weak point |
|---|---|---|---|
| CPU time (used here) | Its CPU seconds | Showing which workload causes extra energy | Idle VMs look free, but they still hold RAM and keep the host on |
| Reserved resources | Its vCPUs and RAM ÷ host total | Charging tenants for what they reserve, as clouds do | Ignores what the VM actually does |
| Equal split | 1 ÷ number of VMs | Simplicity | Fair to nobody |
| Hybrid | Idle split by reservation, active by usage | Closest to how cloud providers model it | Needs both data sets and more explanation |

A good exercise for later: add a `lab:vm_allocated_wall_power_watts` rule using the hybrid key, with the vCPU and memory sizes from the Proxmox API.

## Tested so far

Done in a sandbox on 2026-12-24, without access to pve1:

- `promtool check config` on `prometheus.yml` and both rule files: valid, 12 rules.
- `promtool test rules energy_test.yml`: both test groups pass.
- End to end with Prometheus v3.17.0: a fake Scaphandre endpoint served a Proxmox-style `kvm-id311-namemon-01,...` process, a `pmxcfs` process and a load metric. After relabeling, only 4 `scaph_*` series were stored. The VM came out as `{vmid="311", vm="mon-01"}`, `pmxcfs` and the load metric were dropped, and every `lab:*` rule returned the expected value.
- Grafana 13.3.3 loaded the dashboard from the provisioning file. Every panel query returned data.
- `ansible-lint` (production profile) passes. `--syntax-check` passes.
- The `.deb` was downloaded, its SHA-256 recorded and the binary started (`scaphandre 1.0.2`).

Not yet tested, so check these on the first real run:

- RAPL on pve1 itself (step 1), and that the hardened unit can read it. If Scaphandre logs `Permission denied` on `/proc` or `/sys`, remove the setting named in the error, note it in the journal, and keep the rest.
- The exact Proxmox command line. If `vm` labels are missing, run `curl -s 10.20.3.1:8080/metrics | grep kvm | head -1` and adjust the regex.

## Known limitations

- **CPU package only.** No RAM, disk, GPU or PSU. The wall figure is an estimate until step 6 is done with a plug.
- **Allocation by CPU time** gives no carbon to idle VMs (see above).
- **Static yearly factors.** The real intensity of the French grid changes every hour. It is higher on winter evenings, when gas plants run to cover the peak.
- **Use phase only.** Manufacturing (M in SCI) is not counted. In a low-carbon grid like France's, manufacturing is often the larger part of a device's footprint over its life.
- **Scaphandre's maintenance is slowing** (no packages for 1.0.3, two platforms dropped). The `lab:*` rules exist so it can be replaced without touching the dashboard.

## Next steps

1. **Calibrate** with a smart plug (step 6), then replace the estimate with the plug's reading.
2. **Live carbon intensity**: RTE's éCO2mix open data or the Electricity Maps API give an hourly value for France. A small exporter can publish it as `lab:grid_carbon_intensity_gco2e_per_kwh{source="live"}`, and the dashboard picks it up with no other change.
3. **Embodied emissions (M)**: estimate the PC's manufacturing footprint with the Boavizta API, amortize it over the expected lifetime, and add it as a constant gCO2e per hour.
4. **Kepler in K1 and K2**: run it in k3s on the same host and compare its VM and pod figures with Scaphandre's. That comparison is a good write-up in itself.
5. **An alert** on unusual power (for example a VM above 30 W for an hour), so the AIOps agent can explain energy anomalies as well as outages.

## Exit criteria

- [ ] RAPL `package-0` readable on pve1
- [ ] Firewall rule installed, 8080 reachable from mon-01 only (time out from the laptop)
- [ ] `ansible-playbook energy.yml` runs clean twice, the second time with `changed=0`
- [ ] `scaphandre` target UP in Prometheus, fewer than 10 series, one `vm` label per running VM
- [ ] Dashboard shows data. The per-VM stack adds up to the measured CPU power
- [ ] Smart plug calibration recorded in the journal, constants updated
