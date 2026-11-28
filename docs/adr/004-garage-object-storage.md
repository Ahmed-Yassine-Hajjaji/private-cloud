# ADR-004: Garage for object storage

- Date: September 2026
- Status: accepted

## Context

S3-compatible storage was required, without MinIO (a requirement from the internship supervisor).

## Decision

Garage, run as a container on `s3-01`, with a replication factor of 1.

## Consequences

Lightweight, open source, designed for self-hosting and replication across sites. The cluster layout must be applied before first use. RustFS stays on the list as a point of comparison.
