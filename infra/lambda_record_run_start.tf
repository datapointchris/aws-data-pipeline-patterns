# The main state machine's first step. lambdas/record_run_start.py settles the run's parameters.

data "archive_file" "record_run_start" {
  type        = "zip"
  output_path = "${path.module}/.build/record_run_start.zip"

  source {
    content  = file("${path.module}/../lambdas/record_run_start.py")
    filename = "record_run_start.py"
  }
  dynamic "source" {
    for_each = local.shared_modules
    content {
      content  = file("${local.shared_modules_dir}/${source.value}")
      filename = source.value
    }
  }
}

resource "aws_lambda_function" "record_run_start" {
  function_name    = "${var.name_prefix}-record-run-start"
  description      = "Settle a run's run_id, load_date, log_level and tables, and log that it started."
  role             = aws_iam_role.pipeline.arn
  handler          = "record_run_start.handler"
  runtime          = local.lambda_runtime
  filename         = data.archive_file.record_run_start.output_path
  source_code_hash = data.archive_file.record_run_start.output_base64sha256
  timeout          = 30

  environment {
    variables = {
      PIPELINE_EVENTS_BUCKET = var.bucket
      VENDOR_TABLES          = join(",", local.vendor_tables)
    }
  }
}

resource "aws_cloudwatch_log_group" "record_run_start" {
  name              = "/aws/lambda/${aws_lambda_function.record_run_start.function_name}"
  retention_in_days = var.log_retention_days
}
