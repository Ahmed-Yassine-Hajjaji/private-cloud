# ADR-011: A monitoring VM with Docker Compose before Kubernetes

- Date: 2026-12-11
- Status: accepted

## Context

The roadmap puts observability in phase K2, inside k3s with kube-prometheus-stack. An AIOps and observability internship offer made observability urgent: the AIOps agent (alert, then metrics and logs, then a local LLM diagnosis) needs a working Prometheus, Loki and Alertmanager now, not after Terraform, Ansible and Kubernetes are built.

## Decision

Build the monitoring stack first, on one VM (`mon-01`, `vops`, 10.20.3.11) cloned from the Debian 13 template, with Docker Compose. Every config file lives in Git under `monitoring/`. The VM is created by hand with `qm` and imported into Terraform later. Phase 3 steps 4 to 6 (tokens and Terraform) resume after the AIOps work.

## Consequences

- The agent and its evaluation can start weeks earlier, on real data from the lab and from a real job.
- The same tools (Prometheus, Loki, Alloy, Grafana, Alertmanager) carry over to K2, so the knowledge is not lost. Only the packaging changes, from Compose to Helm.
- Accepted drawbacks: one VM is a single point of failure for monitoring. It is created outside Terraform until it is imported. The stack is migrated once more in K2, and mon-01 is then retired.
