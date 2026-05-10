# Architecture

```
┌──────────────────────────────────────────────────────────────────────┐
│                  AWS Organization (Management Account)               │
│   Terraform (IaC): VPC, IAM cross-account role, SSM, SNS, CW alarms  │
└──────────────────────────────────────────────────────────────────────┘
            │                      │                      │
            ▼                      ▼                      ▼
   ┌──────────────────┐   ┌──────────────────┐   ┌──────────────────┐
   │  Member Acct A   │   │  Member Acct B   │   │  Member Acct N   │
   │  EKS workers     │   │  EKS workers     │   │  EKS workers     │
   │  (EC2 VMs)       │   │  (EC2 VMs)       │   │  (EC2 VMs)       │
   │   • SSM agent    │   │   • SSM agent    │   │   • SSM agent    │
   │   • CW agent     │   │   • CW agent     │   │   • CW agent     │
   │   tag:DiskMon=on │   │   tag:DiskMon=on │   │   tag:DiskMon=on │
   └────────┬─────────┘   └────────┬─────────┘   └────────┬─────────┘
            │  disk_used_percent (CWAgent namespace)      │
            └──────────────────────┬──────────────────────┘
                                   ▼
                    ┌──────────────────────────────┐
                    │  CloudWatch (cross-account)  │
                    │  Metrics + Alarms ≥85%       │
                    │  Central dashboard           │
                    └──────────────┬───────────────┘
                                   ▼
                              ┌─────────┐
                              │   SNS   │
                              └────┬────┘
                                   ▼
                          ┌────────────────┐
                          │   PagerDuty    │──► Email + Slack
                          └────────────────┘

   ┌────────────────────────────────────────────────────────────────┐
   │            Tooling Account — Ansible Control Node              │
   │                                                                │
   │  aws_ec2 dynamic inventory (region + tag filter)               │
   │  STS AssumeRole → DiskMonitorAnsibleRole in each member acct   │
   │  Connection: community.aws.aws_ssm  (no SSH, no bastion)       │
   │  Roles: cloudwatch_agent, disk_enrollment                      │
   └────────────────────────────────────────────────────────────────┘
```

## Component summary

| Concern | Choice |
|---|---|
| Multi-account access | AWS Organizations + cross-account IAM role (`DiskMonitorAnsibleRole`), assumed via STS with `ExternalId` |
| VM access for Ansible | Systems Manager (SSM) Session Manager via `community.aws.aws_ssm` — no SSH keys, no bastion |
| Discovery | `amazon.aws.aws_ec2` dynamic inventory, filtered by `tag:DiskMonitor=enabled` and `tag:Role=eks-worker` |
| Enrollment | Idempotent Ansible role installs CloudWatch Agent, drops config, starts service, writes `/etc/disk-monitor.enrolled` marker |
| Metrics | CloudWatch Agent → `CWAgent` namespace (`disk_used_percent`, `disk_inodes_used_percent`) |
| Aggregation | CloudWatch Cross-Account Observability + central dashboard in tooling account |
| Alerting | CloudWatch Alarm (≥85% for 10 min) → SNS → PagerDuty → email + Slack |
| IaC | **Terraform** provisions all AWS infrastructure: VPCs (3-AZ public/private + IGW + NAT), IAM cross-account role, SSM endpoints, SNS, CloudWatch alarms, central dashboard, Route 53, API Gateway, ALB |
| Server config | **Ansible** is used **only** for in-VM configuration (CloudWatch Agent install + templated config, disk-monitor enrollment marker) — never for AWS resource provisioning |
| Scaling | Terraform module applied to each new member account auto-creates IAM/SSM baseline; tag-driven Ansible inventory then auto-enrolls new VMs on the next run |

> **Separation of concerns:** Terraform = IaC (cloud resources). Ansible =
> configuration management (what runs *inside* the VM). The two never overlap —
> Ansible never creates AWS resources, Terraform never SSHes into hosts.
