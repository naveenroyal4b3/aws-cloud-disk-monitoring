###############################################################################
# Member-account baseline. Apply once per AWS account that owns EKS workers.
#
# Creates:
#   - DiskMonitorAnsibleRole (assumable by the tooling account, ExternalId-gated)
#   - EC2 instance profile with AmazonSSMManagedInstanceCore + CW agent perms
#   - SSM VPC endpoints so private workers can register without internet egress
###############################################################################

variable "tooling_account_id" { type = string }
variable "external_id"        { type = string, sensitive = true }
variable "vpc_id"              { type = string }
variable "private_subnet_ids"  { type = list(string) }

# 1) Cross-account role assumed by the Ansible control node.
data "aws_iam_policy_document" "trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${var.tooling_account_id}:root"]
    }
    condition {
      test     = "StringEquals"
      variable = "sts:ExternalId"
      values   = [var.external_id]
    }
  }
}

resource "aws_iam_role" "ansible" {
  name               = "DiskMonitorAnsibleRole"
  assume_role_policy = data.aws_iam_policy_document.trust.json
}

# Minimum perms for inventory + SSM Run/Session.
data "aws_iam_policy_document" "ansible_inline" {
  statement {
    actions   = ["ec2:DescribeInstances", "ec2:DescribeTags", "ec2:DescribeRegions"]
    resources = ["*"]
  }
  statement {
    actions = [
      "ssm:StartSession", "ssm:TerminateSession", "ssm:ResumeSession",
      "ssm:DescribeInstanceInformation", "ssm:GetConnectionStatus",
      "ssm:SendCommand", "ssm:GetCommandInvocation", "ssm:ListCommandInvocations"
    ]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "ansible_inline" {
  role   = aws_iam_role.ansible.id
  policy = data.aws_iam_policy_document.ansible_inline.json
}

# 2) Instance profile attached to every EKS worker (ships SSM agent on the AMI).
resource "aws_iam_role" "worker" {
  name = "EksWorkerDiskMonitor"
  assume_role_policy = jsonencode({
    Version = "2012-10-17",
    Statement = [{
      Effect = "Allow",
      Principal = { Service = "ec2.amazonaws.com" },
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "worker_ssm" {
  role       = aws_iam_role.worker.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_role_policy_attachment" "worker_cw" {
  role       = aws_iam_role.worker.name
  policy_arn = "arn:aws:iam::aws:policy/CloudWatchAgentServerPolicy"
}

resource "aws_iam_instance_profile" "worker" {
  name = "EksWorkerDiskMonitor"
  role = aws_iam_role.worker.name
}

# 3) SSM interface endpoints so private workers reach SSM without NAT/IGW.
resource "aws_security_group" "ssm" {
  name   = "ssm-endpoints"
  vpc_id = var.vpc_id
  ingress {
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["10.0.0.0/8"]
  }
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

locals { ssm_services = ["ssm", "ssmmessages", "ec2messages"] }

resource "aws_vpc_endpoint" "ssm" {
  for_each            = toset(local.ssm_services)
  vpc_id              = var.vpc_id
  service_name        = "com.amazonaws.${data.aws_region.current.name}.${each.key}"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = var.private_subnet_ids
  security_group_ids  = [aws_security_group.ssm.id]
  private_dns_enabled = true
}

data "aws_region" "current" {}

output "ansible_role_arn" { value = aws_iam_role.ansible.arn }
output "instance_profile" { value = aws_iam_instance_profile.worker.name }
