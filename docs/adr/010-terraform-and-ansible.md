# ADR-010: Terraform creates, Ansible configures

- Date: June 2026
- Status: accepted

## Context

The platform needs both to create resources (VMs, network, firewall) and to configure what runs inside the machines.

## Decision

Terraform (bpg/proxmox provider) creates the infrastructure. Ansible configures the systems. A few versioned scripts prepare the host and the images.

## Consequences

Each tool where it is strongest: Terraform tracks the state of resources, Ansible is agentless and idempotent.
