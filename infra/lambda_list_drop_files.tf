# The ingest state machine's second step. lambdas/list_drop_files.py writes the run's manifest.

data "archive_file" "list_drop_files" {
  type        = "zip"
  output_path = "${path.module}/.build/list_drop_files.zip"

  source {
    content  = file("${path.module}/../lambdas/list_drop_files.py")
    filename = "list_drop_files.py"
  }
  dynamic "source" {
    for_each = local.shared_modules
    content {
      content  = file("${local.shared_modules_dir}/${source.value}")
      filename = source.value
    }
  }
}

resource "aws_lambda_function" "list_drop_files" {
  function_name    = "${var.name_prefix}-list-drop-files"
  description      = "List every vendor file the run loads, and write them to the run's manifest."
  role             = aws_iam_role.pipeline.arn
  handler          = "list_drop_files.handler"
  runtime          = local.lambda_runtime
  filename         = data.archive_file.list_drop_files.output_path
  source_code_hash = data.archive_file.list_drop_files.output_base64sha256
  timeout          = 120

  environment {
    variables = {
      LANDING_BUCKET         = var.landing_bucket
      BUCKET                 = var.bucket
      PIPELINE_EVENTS_BUCKET = var.bucket
    }
  }
}

resource "aws_cloudwatch_log_group" "list_drop_files" {
  name              = "/aws/lambda/${aws_lambda_function.list_drop_files.function_name}"
  retention_in_days = var.log_retention_days
}
