# ADR-008: Remote access through outbound connections

- Date: October 2026
- Status: accepted

## Context

The lab sits behind the flat's ISP box, where ports cannot be opened. A VPN server, on the router or on the host, would be unreachable from the Internet.

## Decision

Remote access starts from inside: Tailscale (on the host or the router) for administration, a GL.iNet Comet KVM with an ATX board for an out-of-band console and power control, and a relay VPS to publish the web console one day.

## Consequences

The home network is never directly exposed. At home, work happens on the router LAN, with a static route to 10.20.0.0/16.

> Update 2026-11: the KVM is not being bought. Mitigations for the missing out-of-band console are listed in [plan.md §9](../../plan.md). Tailscale remains the remote access path (phase 2b).
