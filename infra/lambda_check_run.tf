# The main state machine's check once every table has loaded. lambdas/check_run.py fails the run
# when any table's load_date partition holds no Parquet.

data "archive_file" "check_run" {
  type        = "zip"
  output_path = "${path.module}/.build/check_run.zip"

  source {
    content  = file("${path.module}/../lambdas/check_run.py")
    filename = "check_run.py"
  }
  source {
    content  = file("${path.module}/../pipeline_event_logger.py")
    filename = "pipeline_event_logger.py"
  }
}

resource "aws_lambda_function" "check_run" {
  function_name    = "${var.name_prefix}-check-run"
  description      = "Fail the run unless every table's load_date partition holds Parquet."
  role             = aws_iam_role.check_run.arn
  handler          = "check_run.handler"
  runtime          = "python3.13"
  filename         = data.archive_file.check_run.output_path
  source_code_hash = data.archive_file.check_run.output_base64sha256
  timeout          = 60

  environment {
    variables = {
      GLUE_DATABASE          = aws_glue_catalog_database.pipeline.name
      PIPELINE_EVENTS_BUCKET = var.lake_bucket
    }
  }
}

resource "aws_cloudwatch_log_group" "check_run" {
  name              = "/aws/lambda/${aws_lambda_function.check_run.function_name}"
  retention_in_days = var.log_retention_days
}

resource "aws_iam_role" "check_run" {
  name               = "${var.name_prefix}-check-run"
  assume_role_policy = data.aws_iam_policy_document.lambda_assume.json
}

resource "aws_iam_role_policy_attachment" "check_run_logs" {
  role       = aws_iam_role.check_run.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

resource "aws_iam_role_policy_attachment" "check_run_pipeline_events" {
  role       = aws_iam_role.check_run.name
  policy_arn = aws_iam_policy.write_pipeline_events.arn
}

data "aws_iam_policy_document" "check_run" {
  statement {
    sid       = "ReadTableLocations"
    actions   = ["glue:GetTable"]
    resources = local.glue_catalog_arns
  }

  statement {
    sid       = "ListLoadedPartitions"
    actions   = ["s3:ListBucket"]
    resources = ["arn:aws:s3:::${var.lake_bucket}"]
    condition {
      test     = "StringLike"
      variable = "s3:prefix"
      values   = ["vendor/*"]
    }
  }
}

resource "aws_iam_role_policy" "check_run" {
  name   = "${var.name_prefix}-check-run"
  role   = aws_iam_role.check_run.id
  policy = data.aws_iam_policy_document.check_run.json
}
