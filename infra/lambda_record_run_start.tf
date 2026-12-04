# The main state machine's first step. lambdas/record_run_start.py settles the run's parameters.

data "archive_file" "record_run_start" {
  type        = "zip"
  output_path = "${path.module}/.build/record_run_start.zip"

  source {
    content  = file("${path.module}/../lambdas/record_run_start.py")
    filename = "record_run_start.py"
  }
  source {
    content  = file("${path.module}/../pipeline_event_logger.py")
    filename = "pipeline_event_logger.py"
  }
}

resource "aws_lambda_function" "record_run_start" {
  function_name    = "${var.name_prefix}-record-run-start"
  description      = "Settle a run's run_id, load_date, log_level and tables, and log that it started."
  role             = aws_iam_role.record_run_start.arn
  handler          = "record_run_start.handler"
  runtime          = "python3.13"
  filename         = data.archive_file.record_run_start.output_path
  source_code_hash = data.archive_file.record_run_start.output_base64sha256
  timeout          = 30

  environment {
    variables = {
      PIPELINE_EVENTS_BUCKET = var.lake_bucket
      VENDOR_TABLES          = join(",", local.vendor_tables)
    }
  }
}

resource "aws_cloudwatch_log_group" "record_run_start" {
  name              = "/aws/lambda/${aws_lambda_function.record_run_start.function_name}"
  retention_in_days = var.log_retention_days
}

resource "aws_iam_role" "record_run_start" {
  name               = "${var.name_prefix}-record-run-start"
  assume_role_policy = data.aws_iam_policy_document.lambda_assume.json
}

resource "aws_iam_role_policy_attachment" "record_run_start_logs" {
  role       = aws_iam_role.record_run_start.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

resource "aws_iam_role_policy_attachment" "record_run_start_pipeline_events" {
  role       = aws_iam_role.record_run_start.name
  policy_arn = aws_iam_policy.write_pipeline_events.arn
}
