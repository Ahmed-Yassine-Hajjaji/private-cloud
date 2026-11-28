# ADR-002: Bootstrap with a single local apply

- Date: September 2026
- Status: accepted

## Context

The pipeline that applies Terraform runs on the `ci-01` runner, which is itself a VM created by Terraform. The pipeline therefore cannot create its own machine (a chicken-and-egg problem).

## Decision

The very first `terraform apply` runs from the admin workstation, against the remote state managed by GitLab. There is never a local state.

## Consequences

A single, documented exception. Once the runner is registered, any local apply is forbidden: the workstation only runs `plan`.
