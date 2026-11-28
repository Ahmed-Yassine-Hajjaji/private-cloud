# ADR-009: Proxmox VE as the virtualisation platform

- Date: June 2026
- Status: accepted

## Context

We need an IaaS platform that can be driven by an API and by Terraform, on a single server, with no licence cost.

## Decision

Proxmox VE (KVM, LXC, SDN, firewall, API).

## Consequences

Open source and complete, well suited to a single node. OpenStack (too complex for one server) and VMware vSphere (paid) were ruled out.
