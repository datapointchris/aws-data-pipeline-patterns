# The ingest state machine's second step. lambdas/list_drop_files.py writes the run's manifest.

data "archive_file" "list_drop_files" {
  type        = "zip"
  output_path = "${path.module}/.build/list_drop_files.zip"

  source {
    content  = file("${path.module}/../lambdas/list_drop_files.py")
    filename = "list_drop_files.py"
  }
  source {
    content  = file("${path.module}/../pipeline_event_logger.py")
    filename = "pipeline_event_logger.py"
  }
}

resource "aws_lambda_function" "list_drop_files" {
  function_name    = "${var.name_prefix}-list-drop-files"
  description      = "List every vendor file the run loads, and write them to the run's manifest."
  role             = aws_iam_role.list_drop_files.arn
  handler          = "list_drop_files.handler"
  runtime          = "python3.13"
  filename         = data.archive_file.list_drop_files.output_path
  source_code_hash = data.archive_file.list_drop_files.output_base64sha256
  timeout          = 120

  environment {
    variables = {
      LANDING_BUCKET         = var.landing_bucket
      LAKE_BUCKET            = var.lake_bucket
      PIPELINE_EVENTS_BUCKET = var.lake_bucket
    }
  }
}

resource "aws_cloudwatch_log_group" "list_drop_files" {
  name              = "/aws/lambda/${aws_lambda_function.list_drop_files.function_name}"
  retention_in_days = var.log_retention_days
}

resource "aws_iam_role" "list_drop_files" {
  name               = "${var.name_prefix}-list-drop-files"
  assume_role_policy = data.aws_iam_policy_document.lambda_assume.json
}

resource "aws_iam_role_policy_attachment" "list_drop_files_logs" {
  role       = aws_iam_role.list_drop_files.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

resource "aws_iam_role_policy_attachment" "list_drop_files_pipeline_events" {
  role       = aws_iam_role.list_drop_files.name
  policy_arn = aws_iam_policy.write_pipeline_events.arn
}

data "aws_iam_policy_document" "list_drop_files" {
  statement {
    sid       = "ListVendorFiles"
    actions   = ["s3:ListBucket"]
    resources = ["arn:aws:s3:::${var.landing_bucket}"]
    condition {
      test     = "StringLike"
      variable = "s3:prefix"
      values   = ["vendor/*"]
    }
  }

  statement {
    sid       = "WriteManifest"
    actions   = ["s3:PutObject"]
    resources = ["arn:aws:s3:::${var.lake_bucket}/pipeline_manifests/*"]
  }
}

resource "aws_iam_role_policy" "list_drop_files" {
  name   = "${var.name_prefix}-list-drop-files"
  role   = aws_iam_role.list_drop_files.id
  policy = data.aws_iam_policy_document.list_drop_files.json
}
