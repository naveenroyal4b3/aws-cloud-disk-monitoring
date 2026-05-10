###############################################################################
# Tooling-account observability. Apply once.
#
# Creates:
#   - CloudWatch Cross-Account Observability sink + access for member accts
#   - Central CloudWatch dashboard (disk_used_percent across accounts)
#   - Composite alarm: any source account >= 85% for 10 min  -> SNS -> PagerDuty
###############################################################################

variable "source_account_ids" { type = list(string) }
variable "pagerduty_endpoint" { type = string, sensitive = true }

# 1) Cross-Account Observability monitoring sink (in tooling account).
resource "aws_oam_sink" "central" {
  name = "disk-monitor-sink"
}

resource "aws_oam_sink_policy" "allow_members" {
  sink_identifier = aws_oam_sink.central.id
  policy = jsonencode({
    Version = "2012-10-17",
    Statement = [{
      Effect    = "Allow",
      Principal = { AWS = [for a in var.source_account_ids : "arn:aws:iam::${a}:root"] },
      Action    = ["oam:CreateLink", "oam:UpdateLink"],
      Resource  = "*",
      Condition = {
        "ForAllValues:StringEquals" = {
          "oam:ResourceTypes" = ["AWS::CloudWatch::Metric"]
        }
      }
    }]
  })
}

# 2) Alerting pipeline.
resource "aws_sns_topic" "disk_alerts" {
  name = "disk-monitor-alerts"
}

resource "aws_sns_topic_subscription" "pagerduty" {
  topic_arn              = aws_sns_topic.disk_alerts.arn
  protocol               = "https"
  endpoint               = var.pagerduty_endpoint
  endpoint_auto_confirms = true
}

# Per-source-account alarm on the worst host's disk_used_percent.
resource "aws_cloudwatch_metric_alarm" "disk_high" {
  for_each            = toset(var.source_account_ids)
  alarm_name          = "disk-used-percent-high-${each.key}"
  comparison_operator = "GreaterThanOrEqualToThreshold"
  evaluation_periods  = 2
  threshold           = 85
  alarm_actions       = [aws_sns_topic.disk_alerts.arn]
  metric_query {
    id          = "p99"
    return_data = true
    metric {
      namespace   = "CWAgent"
      metric_name = "disk_used_percent"
      period      = 300
      stat        = "Maximum"
      dimensions  = { AccountId = each.key }
    }
  }
}

# 3) Central dashboard.
resource "aws_cloudwatch_dashboard" "disk" {
  dashboard_name = "DiskUtilization-AllAccounts"
  dashboard_body = jsonencode({
    widgets = [{
      type = "metric", x = 0, y = 0, width = 24, height = 9,
      properties = {
        title  = "disk_used_percent — all accounts",
        view   = "timeSeries", stacked = false, region = "us-east-1",
        metrics = [
          for a in var.source_account_ids :
          ["CWAgent", "disk_used_percent", "AccountId", a, { stat = "Maximum", label = "Acct ${a}" }]
        ],
        yAxis = { left = { min = 0, max = 100 } },
        annotations = { horizontal = [{ value = 85, label = "Alert", color = "#d62728" }] }
      }
    }]
  })
}

output "sink_arn"   { value = aws_oam_sink.central.arn }
output "alerts_sns" { value = aws_sns_topic.disk_alerts.arn }
