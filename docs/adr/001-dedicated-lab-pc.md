# ADR-001: Lab on a dedicated PC at home

- Date: October 2026
- Status: accepted

## Context

The project had to continue after the internship, without TEKKNOW's infrastructure. Several options were compared: a rented dedicated server, a cloud VM with nested virtualisation, a mini PC, a second-hand workstation, and a gaming PC. Constraints: a budget of about €1,200, a shared flat (noise, space), no public IP address, and a GPU for the LLM topic.

## Decision

A PC dedicated to the project: Ryzen 7 5800X3D, 32 GB DDR4, 512 GB SSD, RTX 4060 8 GB. It is cabled to a GL.iNet Beryl AX router running as a repeater on the flat's Wi-Fi.

## Consequences

The GPU is inside the machine, no external dock needed. No public address, so remote access must use outbound solutions (ADR-008). Storage and memory are tight for the full target. The GMKtec K8 Plus mini PC, considered for a while, was dropped.

> Update 2026-11-25: RAM upgraded to 64 GB (4 × 16 GB at 3200 MT/s), which lets the Kubernetes track and the optional topics run alongside the core platform.
