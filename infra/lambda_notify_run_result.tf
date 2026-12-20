# Emails the run's result. The main state machine's last state invokes it after a success, and
# eventbridge_main_run_failed.tf invokes it after a failure, a timeout or an abort.

data "archive_file" "notify_run_result" {
  type        = "zip"
  output_path = "${path.module}/.build/notify_run_result.zip"

  source {
    content  = file("${path.module}/../lambdas/notify_run_result.py")
    filename = "notify_run_result.py"
  }
  dynamic "source" {
    for_each = local.shared_modules
    content {
      content  = file("${local.shared_modules_dir}/${source.value}")
      filename = source.value
    }
  }
}

resource "aws_lambda_function" "notify_run_result" {
  function_name    = "${var.name_prefix}-notify-run-result"
  description      = "Record how a run ended, and email its warnings, errors and Athena query."
  role             = aws_iam_role.pipeline.arn
  handler          = "notify_run_result.handler"
  runtime          = local.lambda_runtime
  filename         = data.archive_file.notify_run_result.output_path
  source_code_hash = data.archive_file.notify_run_result.output_base64sha256
  timeout          = 120

  environment {
    variables = {
      GLUE_DATABASE          = aws_glue_catalog_database.pipeline.name
      PIPELINE_EVENTS_BUCKET = var.bucket
      RUN_RESULT_TOPIC_ARN   = aws_sns_topic.run_result.arn
    }
  }
}

resource "aws_cloudwatch_log_group" "notify_run_result" {
  name              = "/aws/lambda/${aws_lambda_function.notify_run_result.function_name}"
  retention_in_days = var.log_retention_days
}
