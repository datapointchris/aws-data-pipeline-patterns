# The durable Lambda the ingest state machine waits on. lambdas/wait_for_drop_marker.py checks for
# the vendor's drop marker, then returns the state machine's task token.
#
# Three things differ from an ordinary Lambda:
# - durable_config makes it durable. It can only be set when the function is created, so adding
#   or removing it replaces the function.
# - publish and the live alias give it a qualified ARN. A durable function invoked by its bare ARN
#   or $LATEST runs as an ordinary invocation, and no durable execution starts.
# - It is zipped from infra/.build/wait_for_drop_marker, which
#   lambdas/build_wait_for_drop_marker_bundle.sh fills with the handler, the logger and the durable
#   execution SDK. The SDK is bundled rather than taken from the runtime, whose copy can change
#   between runtime patches.

data "archive_file" "wait_for_drop_marker" {
  type        = "zip"
  source_dir  = "${path.module}/.build/wait_for_drop_marker"
  output_path = "${path.module}/.build/wait_for_drop_marker.zip"
}

resource "aws_lambda_function" "wait_for_drop_marker" {
  function_name    = "${var.name_prefix}-wait-for-drop-marker"
  description      = "Wait for the vendor's drop marker, then return the ingest state machine's task token."
  role             = aws_iam_role.pipeline.arn
  handler          = "wait_for_drop_marker.handler"
  runtime          = local.lambda_runtime
  filename         = data.archive_file.wait_for_drop_marker.output_path
  source_code_hash = data.archive_file.wait_for_drop_marker.output_base64sha256
  publish          = true

  # One invocation runs one check or one step. The whole wait is bounded by execution_timeout.
  timeout = 60

  durable_config {
    execution_timeout = (var.drop_wait_hours + 1) * 3600
    retention_period  = 7
  }

  environment {
    variables = {
      LANDING_BUCKET         = var.landing_bucket
      PIPELINE_EVENTS_BUCKET = var.bucket
      DROP_WAIT_HOURS        = var.drop_wait_hours
    }
  }
}

resource "aws_lambda_alias" "wait_for_drop_marker_live" {
  name             = "live"
  function_name    = aws_lambda_function.wait_for_drop_marker.function_name
  function_version = aws_lambda_function.wait_for_drop_marker.version
}

resource "aws_cloudwatch_log_group" "wait_for_drop_marker" {
  name              = "/aws/lambda/${aws_lambda_function.wait_for_drop_marker.function_name}"
  retention_in_days = var.log_retention_days
}
