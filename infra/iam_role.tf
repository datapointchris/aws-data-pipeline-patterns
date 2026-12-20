# The one IAM role that every component runs as: each Lambda, each Glue job, the ECS task as both
# its execution role and its task role, and each state machine. A new permission is a statement here.

data "aws_iam_policy_document" "pipeline_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type = "Service"
      identifiers = [
        "lambda.amazonaws.com",
        "glue.amazonaws.com",
        "ecs-tasks.amazonaws.com",
        "states.amazonaws.com",
      ]
    }
  }
}

resource "aws_iam_role" "pipeline" {
  name               = var.name_prefix
  assume_role_policy = data.aws_iam_policy_document.pipeline_assume.json
}

# Lambda and Glue logs, the durable Lambda's checkpoints, and ECS pulling the image and writing its logs.
resource "aws_iam_role_policy_attachment" "pipeline" {
  for_each = toset([
    "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole",
    "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicDurableExecutionRolePolicy",
    "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy",
  ])
  role       = aws_iam_role.pipeline.name
  policy_arn = each.value
}

data "aws_iam_policy_document" "pipeline" {
  statement {
    sid       = "ReadAndWriteBucket"
    actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject", "s3:AbortMultipartUpload"]
    resources = ["arn:aws:s3:::${var.bucket}/*"]
  }

  statement {
    sid     = "ReadSourceBuckets"
    actions = ["s3:GetObject"]
    resources = [
      "arn:aws:s3:::${var.landing_bucket}/*",
      "arn:aws:s3:::${var.artifact_bucket}/${var.name_prefix}/*",
      "arn:aws:s3:::${var.scd2_source_bucket}/*",
    ]
  }

  statement {
    sid     = "ListBuckets"
    actions = ["s3:ListBucket"]
    resources = [
      "arn:aws:s3:::${var.bucket}",
      "arn:aws:s3:::${var.landing_bucket}",
      "arn:aws:s3:::${var.scd2_source_bucket}",
    ]
  }

  # compute-scd2-load-stats reads SCD2 tables in other databases, so reading reaches every database.
  statement {
    sid     = "ReadCatalog"
    actions = ["glue:GetDatabase", "glue:GetTable", "glue:GetPartitions"]
    resources = [
      "arn:aws:glue:${var.aws_region}:${local.account_id}:catalog",
      "arn:aws:glue:${var.aws_region}:${local.account_id}:database/*",
      "arn:aws:glue:${var.aws_region}:${local.account_id}:table/*/*",
    ]
  }

  # check-run creates and moves each vendor table's current table, such as customers.
  statement {
    sid     = "PointCurrentTables"
    actions = ["glue:CreateTable", "glue:UpdateTable"]
    resources = concat(
      [
        "arn:aws:glue:${var.aws_region}:${local.account_id}:catalog",
        "arn:aws:glue:${var.aws_region}:${local.account_id}:database/${var.glue_database_name}",
      ],
      [for table in local.vendor_tables : "arn:aws:glue:${var.aws_region}:${local.account_id}:table/${var.glue_database_name}/${table}"],
    )
  }

  # The state machines start the Lambdas, the Glue jobs, the ECS task and each other, and .sync
  # follows and stops what it started. Every component's name starts with name_prefix.
  statement {
    sid = "RunPipelineComponents"
    actions = [
      "lambda:InvokeFunction",
      "glue:StartJobRun",
      "glue:GetJobRun",
      "glue:GetJobRuns",
      "glue:BatchStopJobRun",
      "states:StartExecution",
      "states:DescribeExecution",
      "states:StopExecution",
      "ecs:RunTask",
      "ecs:DescribeTasks",
      "ecs:StopTask",
    ]
    resources = [
      "arn:aws:lambda:${var.aws_region}:${local.account_id}:function:${var.name_prefix}-*",
      "arn:aws:glue:${var.aws_region}:${local.account_id}:job/${var.name_prefix}-*",
      "arn:aws:states:${var.aws_region}:${local.account_id}:stateMachine:${var.name_prefix}-*",
      "arn:aws:states:${var.aws_region}:${local.account_id}:execution:${var.name_prefix}-*:*",
      "arn:aws:ecs:${var.aws_region}:${local.account_id}:task-definition/${var.name_prefix}-*:*",
      "arn:aws:ecs:${var.aws_region}:${local.account_id}:task/${var.name_prefix}/*",
    ]
  }

  # Starting the ECS task hands it this role.
  statement {
    sid       = "PassRoleToLoadTask"
    actions   = ["iam:PassRole"]
    resources = [aws_iam_role.pipeline.arn]
  }

  # .sync learns that an ECS task or a child execution ended through these managed EventBridge rules.
  statement {
    sid       = "ManageSyncEventsRules"
    actions   = ["events:PutTargets", "events:PutRule", "events:DescribeRule"]
    resources = ["arn:aws:events:${var.aws_region}:${local.account_id}:rule/StepFunctionsGetEventsFor*"]
  }

  statement {
    sid       = "EmailRunResult"
    actions   = ["sns:Publish"]
    resources = [aws_sns_topic.run_result.arn]
  }

  # SNS encrypts each published message under the topic's key, on the publisher's own grant.
  statement {
    sid       = "EncryptRunResult"
    actions   = ["kms:GenerateDataKey", "kms:Decrypt"]
    resources = [aws_kms_key.run_result.arn]
  }

  # A task token names the execution it belongs to, and log delivery takes no resource-level
  # permission, so these calls take "*".
  statement {
    sid = "ReturnTaskTokensAndDeliverExecutionLogs"
    actions = [
      "states:SendTaskSuccess",
      "states:SendTaskFailure",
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

  statement {
    sid       = "WriteGlueJobMetrics"
    actions   = ["cloudwatch:PutMetricData"]
    resources = ["*"]
    condition {
      test     = "StringEquals"
      variable = "cloudwatch:namespace"
      values   = ["Glue"]
    }
  }
}

resource "aws_iam_role_policy" "pipeline" {
  name   = var.name_prefix
  role   = aws_iam_role.pipeline.id
  policy = data.aws_iam_policy_document.pipeline.json
}
