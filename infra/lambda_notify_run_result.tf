# Emails the run's result. The main state machine's last state invokes it after a success, and
# eventbridge_main_run_failed.tf invokes it after a failure, a timeout or an abort.

data "archive_file" "notify_run_result" {
  type        = "zip"
  output_path = "${path.module}/.build/notify_run_result.zip"

  source {
    content  = file("${path.module}/../lambdas/notify_run_result.py")
    filename = "notify_run_result.py"
  }
  source {
    content  = file("${path.module}/../pipeline_event_logger.py")
    filename = "pipeline_event_logger.py"
  }
}

resource "aws_lambda_function" "notify_run_result" {
  function_name    = "${var.name_prefix}-notify-run-result"
  description      = "Record how a run ended, and email its warnings, errors and Athena query."
  role             = aws_iam_role.notify_run_result.arn
  handler          = "notify_run_result.handler"
  runtime          = "python3.13"
  filename         = data.archive_file.notify_run_result.output_path
  source_code_hash = data.archive_file.notify_run_result.output_base64sha256
  timeout          = 120

  environment {
    variables = {
      GLUE_DATABASE          = aws_glue_catalog_database.pipeline.name
      PIPELINE_EVENTS_BUCKET = var.lake_bucket
      RUN_RESULT_TOPIC_ARN   = aws_sns_topic.run_result.arn
    }
  }
}

resource "aws_cloudwatch_log_group" "notify_run_result" {
  name              = "/aws/lambda/${aws_lambda_function.notify_run_result.function_name}"
  retention_in_days = var.log_retention_days
}

resource "aws_iam_role" "notify_run_result" {
  name               = "${var.name_prefix}-notify-run-result"
  assume_role_policy = data.aws_iam_policy_document.lambda_assume.json
}

resource "aws_iam_role_policy_attachment" "notify_run_result_logs" {
  role       = aws_iam_role.notify_run_result.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

resource "aws_iam_role_policy_attachment" "notify_run_result_pipeline_events" {
  role       = aws_iam_role.notify_run_result.name
  policy_arn = aws_iam_policy.write_pipeline_events.arn
}

data "aws_iam_policy_document" "notify_run_result" {
  statement {
    sid       = "ListRunEvents"
    actions   = ["s3:ListBucket"]
    resources = ["arn:aws:s3:::${var.lake_bucket}"]
    condition {
      test     = "StringLike"
      variable = "s3:prefix"
      values   = ["pipeline_events/*"]
    }
  }

  statement {
    sid       = "ReadRunEvents"
    actions   = ["s3:GetObject"]
    resources = ["arn:aws:s3:::${var.lake_bucket}/pipeline_events/*"]
  }

  statement {
    sid       = "EmailRunResult"
    actions   = ["sns:Publish"]
    resources = [aws_sns_topic.run_result.arn]
  }
}

resource "aws_iam_role_policy" "notify_run_result" {
  name   = "${var.name_prefix}-notify-run-result"
  role   = aws_iam_role.notify_run_result.id
  policy = data.aws_iam_policy_document.notify_run_result.json
}
