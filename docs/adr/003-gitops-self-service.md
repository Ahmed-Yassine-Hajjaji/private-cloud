# ADR-003: GitOps self-service

- Date: September 2026
- Status: accepted

## Context

Users must be able to request a VM. If the API called Proxmox directly, the real infrastructure would drift from its description in Git.

## Decision

The Go API creates nothing itself: it edits `infra/vms.auto.tfvars.json` through a branch, a commit and a merge request, as a robot account that cannot merge. The pipeline plans, a human merges, and the apply runs from `main`. The real state is read with a read-only Proxmox token.

## Consequences

Every VM maps to a reviewed line of code. Full traceability. An approval step. The trade-off is a delay between the request and the VM existing. Using JSON avoids generating HCL from Go.
