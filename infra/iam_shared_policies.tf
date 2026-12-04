# Policies attached to several roles. Each role's own file attaches the ones it needs.


# ---------------------------------------------------------------- every component

# Every Lambda, Glue job and container writes its events through PipelineEventLogger.
data "aws_iam_policy_document" "write_pipeline_events" {
  statement {
    sid       = "WritePipelineEvents"
    actions   = ["s3:PutObject"]
    resources = ["arn:aws:s3:::${var.lake_bucket}/pipeline_events/*"]
  }
}

resource "aws_iam_policy" "write_pipeline_events" {
  name   = "${var.name_prefix}-write-pipeline-events"
  policy = data.aws_iam_policy_document.write_pipeline_events.json
}


# ---------------------------------------------------------------- every Glue job

# What a Glue job needs to start and log, written out in place of AWSGlueServiceRole. That managed
# policy grants glue:* on every resource, which includes glue:CreateTable and glue:UpdateTable.
# Terraform owns every table here, so no job role may hold either.
data "aws_iam_policy_document" "glue_job_runtime" {
  statement {
    sid       = "ReadJobScripts"
    actions   = ["s3:GetObject"]
    resources = ["arn:aws:s3:::${var.artifact_bucket}/${var.name_prefix}/*"]
  }

  statement {
    sid = "WriteJobLogs"
    actions = [
      "logs:CreateLogGroup",
      "logs:CreateLogStream",
      "logs:PutLogEvents",
    ]
    resources = ["arn:aws:logs:${var.aws_region}:${local.account_id}:log-group:/aws-glue/*"]
  }

  statement {
    sid       = "WriteJobMetrics"
    actions   = ["cloudwatch:PutMetricData"]
    resources = ["*"]
    condition {
      test     = "StringEquals"
      variable = "cloudwatch:namespace"
      values   = ["Glue"]
    }
  }
}

resource "aws_iam_policy" "glue_job_runtime" {
  name   = "${var.name_prefix}-glue-job-runtime"
  policy = data.aws_iam_policy_document.glue_job_runtime.json
}


# ---------------------------------------------------------------- every state machine

# Step Functions delivers execution logs through CloudWatch Logs' log delivery API, which takes no
# resource-level permissions.
data "aws_iam_policy_document" "state_machine_logging" {
  statement {
    sid = "DeliverExecutionLogs"
    actions = [
      "logs:CreateLogDelivery",
      "logs:GetLogDelivery",
      "logs:UpdateLogDelivery",
      "logs:DeleteLogDelivery",
      "logs:ListLogDeliveries",
      "logs:PutResourcePolicy",
      "logs:DescribeResourcePolicies",
      "logs:DescribeLogGroups",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_policy" "state_machine_logging" {
  name   = "${var.name_prefix}-state-machine-logging"
  policy = data.aws_iam_policy_document.state_machine_logging.json
}
