# ADR-005: Separate tokens for plan and apply

- Date: September 2026
- Status: accepted

## Context

A protected CI variable is only passed to protected branches, so a merge request pipeline does not receive it. GitLab also refuses to mask the full format of a Proxmox token (`user@pve!id=secret`).

## Decision

A merge request plan uses `reader@pve!ci` (read role, masked variable). Plan and apply on `main` use `terraform@pve!ci` (write role, masked and protected variable). Only the secret UUID is stored. The full token string is rebuilt inside the pipeline.

## Consequences

A merge request can never change the infrastructure. The saved plan contains the write token, so the artifact is kept for one day only.
