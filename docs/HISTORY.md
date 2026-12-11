# History and lessons learned

## Timeline

| Date | Event |
|---|---|
| 7 June 2026 | First contact with the internship supervisor (TEKKNOW) |
| 16 June | Preparation: Terraform, Ansible, k3s, llm-d theory |
| 23 June | Scope of the three topics agreed. GitLab repositories and an issue → branch → MR workflow |
| 29 June | Proposal for a segmented architecture (public, compute, data, observability, VPN) |
| 1 July | Internship starts |
| 7 July | Recommendations: Terraform from GitLab, 4 images, daily backups, a web platform, S3 without MinIO |
| 8 July | Remote server unreachable after switching to the Proxmox kernel (no fallback access) |
| 15 August | The 4 MRs merged. Validate and plan pass, apply on `main` fails |
| End of August | Two VMs created (web-01, db-01). Go API started. Internship ends |
| September | Audit of v1 (22 findings). Design and writing of v2, validated offline |
| October | Personal lab: dedicated PC and router. Proxmox host audited and hardened (phase 1) |
| November | RAM upgraded to 64 GB, BIOS updated. Kubernetes and DevSecOps track (K1 to K3) added to the plan |

## What the v1 audit revealed

- **A1: local Terraform state**, invisible to the pipeline. Fix: remote state managed by GitLab, with locking.
- **A2: apply depended on another pipeline** ("tfplan: no such file"). Fix: `needs: [plan]` in the same pipeline, manual apply on `main`.
- **A3: secrets exposed** in conversations. Fix: revoke every v1 secret. A strict no-exposure rule.

## Incidents and lessons

- The runner could not read a key under `/root`: a CI job runs as another identity. In v2, the runner has its own VM and each job a throwaway container.
- RHEL 9 VMs froze: RHEL 9 requires `x86-64-v2`. In v2, the `x86-64-v2-AES` CPU type is used everywhere.
- Server unreachable after a kernel change: open the rescue console before any network or kernel change.
