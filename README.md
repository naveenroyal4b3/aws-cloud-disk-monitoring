# Cloud Disk Monitoring — AWS

Detect low disk space on EKS worker EC2s across **many AWS accounts** before
they cause downtime.

- **Terraform** = AWS infrastructure (IaC).
- **Ansible** = in-VM configuration only.

See [docs/architecture.md](docs/architecture.md) for the diagram.

## Scope

- **In:** EC2 VMs (EKS workers) tagged `DiskMonitor=enabled` across multiple
  member accounts of one AWS Organization.
- **Out:** Azure, GCP, on-prem, container/pod-level metrics, third-party
  monitoring platforms.

## Assignment requirements → where it lives

### 1. Ease of Access & Management

| Question | Answer | Code |
|---|---|---|
| Securely manage VMs across many accounts? | AWS Organizations + cross-account IAM role `DiskMonitorAnsibleRole` assumed via STS, **gated by `ExternalId`** | [terraform/member_account_baseline/main.tf](terraform/member_account_baseline/main.tf) |
| How does Ansible connect? | `community.aws.aws_ssm` over SSM Session Manager — **no SSH, no bastion, no public IPs**. Inventory plugin uses `assume_role_arn` + `assume_role_external_id` natively. | [ansible/inventory/accounts/account_a.aws_ec2.yml](ansible/inventory/accounts/account_a.aws_ec2.yml) |

### 2. Data Collection & Aggregation

| Question | Answer | Code |
|---|---|---|
| Gather disk usage from all VMs? | CloudWatch Agent installed by Ansible role; emits `disk_used_percent` and `disk_inodes_used_percent` to the `CWAgent` namespace. | [ansible/roles/cloudwatch_agent](ansible/roles/cloudwatch_agent) |
| Centralize and present? | **CloudWatch Cross-Account Observability** sink in the tooling account aggregates metrics from every member; one central dashboard + per-account alarms → SNS → PagerDuty → Slack/Email. | [terraform/tooling_account/main.tf](terraform/tooling_account/main.tf) |

### 3. Scalability

| Question | Answer | Code |
|---|---|---|
| Onboard new accounts? | Terraform module re-applied per account; one-line helper drops a new inventory file. | [scripts/onboard-account.sh](scripts/onboard-account.sh), [terraform/member_account_baseline](terraform/member_account_baseline) |
| Onboard new VMs? | Tag-driven discovery — any EC2 with `DiskMonitor=enabled` + `Role=eks-worker` is picked up by the dynamic inventory on the next run; no human action needed. | [ansible/inventory/accounts/account_a.aws_ec2.yml](ansible/inventory/accounts/account_a.aws_ec2.yml) |
| Run-time scale? | `forks=25` in [ansible.cfg](ansible/ansible.cfg); roles are idempotent so safe to run on a schedule (cron / GitHub Actions / AWX). |

## Layout

```
ansible/
  ansible.cfg
  inventory/accounts/      # one aws_ec2.yml per member account (assume_role + ExternalId)
  group_vars/all.yml
  roles/
    cloudwatch_agent/      # install + configure CW agent
    disk_enrollment/       # verify SSM agent, write enrollment marker
  playbooks/
    enroll_disk_monitoring.yml
    verify_metrics.yml
terraform/
  member_account_baseline/ # IAM role+ExternalId, instance profile, SSM endpoints
  tooling_account/         # Cross-Account Observability sink, alarms, dashboard, SNS
scripts/
  onboard-account.sh       # scaffold a new inventory file
docs/
  architecture.md
  architecture.png
```

## Run

```bash
export DISK_MON_EXTERNAL_ID='<shared-secret>'
cd ansible
ansible-galaxy install -r requirements.yml
ansible-inventory --graph
ansible-playbook playbooks/enroll_disk_monitoring.yml
```

## Onboard a new account

```bash
./scripts/onboard-account.sh 333333333333 acmecorp
# then follow the printed Terraform + tagging steps.
```
