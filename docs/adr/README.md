# Architecture decision records

Each record explains one structural decision: the context, what was chosen, and what we accept as a consequence.

| ADR | Decision |
|---|---|
| [001](001-dedicated-lab-pc.md) | Lab on a dedicated PC at home |
| [002](002-bootstrap-local-apply.md) | Bootstrap with a single local apply |
| [003](003-gitops-self-service.md) | GitOps self-service |
| [004](004-garage-object-storage.md) | Garage for object storage |
| [005](005-separate-plan-apply-tokens.md) | Separate tokens for plan and apply |
| [006](006-cpu-x86-64-v2-aes.md) | CPU type x86-64-v2-AES |
| [007](007-ext4-lvm-thin.md) | ext4 with LVM-thin on a single SSD |
| [008](008-outbound-remote-access.md) | Remote access through outbound connections |
| [009](009-proxmox-ve.md) | Proxmox VE as the virtualisation platform |
| [010](010-terraform-and-ansible.md) | Terraform creates, Ansible configures |
| [011](011-monitoring-vm-before-kubernetes.md) | A monitoring VM with Docker Compose before Kubernetes |
| [012](012-scaphandre-on-the-host.md) | Energy measured by Scaphandre on the host, Kepler later in Kubernetes |

Template: [000-template.md](000-template.md).
