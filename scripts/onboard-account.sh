#!/usr/bin/env bash
# Onboard a new AWS member account into disk monitoring.
#
# Usage:  ./scripts/onboard-account.sh <account_id> <short_name>
# Example: ./scripts/onboard-account.sh 333333333333 acmecorp
set -euo pipefail

ACCT_ID="${1:?account id required}"
NAME="${2:?short name required}"
INV_DIR="$(cd "$(dirname "$0")/../ansible/inventory/accounts" && pwd)"
TEMPLATE="${INV_DIR}/account_a.aws_ec2.yml"
TARGET="${INV_DIR}/${NAME}.aws_ec2.yml"

[[ -f "$TARGET" ]] && { echo "exists: $TARGET"; exit 1; }

sed -E "s/[0-9]{12}:role/${ACCT_ID}:role/" "$TEMPLATE" > "$TARGET"

cat <<EOF
Created $TARGET

Next:
  1) cd terraform/member_account_baseline
     terraform apply -var tooling_account_id=<TOOLING> \\
                     -var external_id=\$DISK_MON_EXTERNAL_ID \\
                     -var vpc_id=<VPC> -var private_subnet_ids='["subnet-..."]'
     # use a provider alias / AWS_PROFILE that targets account ${ACCT_ID}
  2) Tag worker EC2s:  DiskMonitor=enabled  Role=eks-worker
  3) Add ${ACCT_ID} to source_account_ids in terraform/tooling_account
     terraform apply
  4) ansible-playbook ansible/playbooks/enroll_disk_monitoring.yml
EOF
