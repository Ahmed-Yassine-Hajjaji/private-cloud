# ADR-012: Measure energy with Scaphandre on the Proxmox host, Kepler later in Kubernetes

- Date: 2026-12-24
- Status: accepted

## Context

The lab needs energy and carbon figures per host and per VM, in the existing Prometheus and Grafana stack on mon-01. The only power sensor on the machine is the CPU's RAPL counter. It exists on bare metal only, it is readable by root only (CVE-2020-8694), and on the Ryzen 7 5800X3D it covers the CPU package and nothing else. There is no Kubernetes yet (phase K1 is planned).

The two open source candidates read the same counter:

- **Scaphandre**: a Rust binary for any Linux host, with a `.deb` for v1.0.2. Releases are slowing down: 1.0.3 (July 2026) is source only, and RHEL and Windows packaging were dropped.
- **Kepler**: CNCF Sandbox, very active (v0.14.3 in December 2026), with native VM metrics and experimental GPU support. It is built for Kubernetes. Outside a cluster it means a container runtime or a build from source.

## Decision

Run Scaphandre 1.0.2 on pve1 as a hardened systemd unit installed by Ansible, pinned by SHA-256. Prometheus on mon-01 scrapes it through the `vops` gateway. VM names are taken from the Proxmox `kvm` command line with relabeling, because Scaphandre's `--qemu` flag only understands libvirt. Dashboards and alerts use only `lab:*` recording rules, so the exporter can be swapped.

Re-evaluate in phase K1: deploy Kepler in k3s and compare it with Scaphandre on the same host.

## Consequences

- Real measurements now, with one binary and no container runtime on the hypervisor. Proxmox recommends Docker inside a VM, not on the host, because Docker's iptables rules collide with the Proxmox firewall.
- The exporter runs as root, limited by systemd to two capabilities and a read-only filesystem, and reachable only by mon-01 (bind address, systemd IP filter and Proxmox firewall).
- Accepted drawbacks: a tool whose maintenance is slowing, no GPU and no idle/active split, a regex that depends on how Proxmox builds its `kvm` command line, and a package whose metadata gives the wrong version (`0.5.0-1`).
