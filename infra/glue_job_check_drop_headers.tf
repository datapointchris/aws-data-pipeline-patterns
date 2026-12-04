# The ingest state machine's last step, a Glue Python shell job. glue_jobs/check_drop_headers.py
# checks every file in the run's manifest against its table in the catalog.

resource "aws_s3_object" "check_drop_headers_script" {
  bucket = var.artifact_bucket
  key    = "${var.name_prefix}/check_drop_headers.py"
  source = "${path.module}/../glue_jobs/check_drop_headers.py"
  etag   = filemd5("${path.module}/../glue_jobs/check_drop_headers.py")
}

resource "aws_glue_job" "check_drop_headers" {
  name         = "${var.name_prefix}-check-drop-headers"
  description  = "Check every file's header in the run's manifest against its table in the Glue Catalog."
  role_arn     = aws_iam_role.check_drop_headers.arn
  glue_version = "3.0"
  max_capacity = 0.0625
  timeout      = 30
  max_retries  = 0

  command {
    name            = "pythonshell"
    python_version  = "3.9"
    script_location = "s3://${var.artifact_bucket}/${aws_s3_object.check_drop_headers_script.key}"
  }

  default_arguments = {
    "--extra-py-files"         = "s3://${var.artifact_bucket}/${aws_s3_object.pipeline_event_logger_module.key}"
    "--lake_bucket"            = var.lake_bucket
    "--glue_database"          = aws_glue_catalog_database.pipeline.name
    "--pipeline_events_bucket" = var.lake_bucket
  }
}

resource "aws_iam_role" "check_drop_headers" {
  name               = "${var.name_prefix}-check-drop-headers"
  assume_role_policy = data.aws_iam_policy_document.glue_assume.json
}

resource "aws_iam_role_policy_attachment" "check_drop_headers_runtime" {
  role       = aws_iam_role.check_drop_headers.name
  policy_arn = aws_iam_policy.glue_job_runtime.arn
}

resource "aws_iam_role_policy_attachment" "check_drop_headers_pipeline_events" {
  role       = aws_iam_role.check_drop_headers.name
  policy_arn = aws_iam_policy.write_pipeline_events.arn
}

data "aws_iam_policy_document" "check_drop_headers" {
  statement {
    sid       = "ReadManifest"
    actions   = ["s3:GetObject"]
    resources = ["arn:aws:s3:::${var.lake_bucket}/pipeline_manifests/*"]
  }

  statement {
    sid       = "ReadVendorHeaders"
    actions   = ["s3:GetObject"]
    resources = ["arn:aws:s3:::${var.landing_bucket}/vendor/*"]
  }

  statement {
    sid       = "ReadTableColumns"
    actions   = ["glue:GetTable"]
    resources = local.glue_catalog_arns
  }
}

resource "aws_iam_role_policy" "check_drop_headers" {
  name   = "${var.name_prefix}-check-drop-headers"
  role   = aws_iam_role.check_drop_headers.id
  policy = data.aws_iam_policy_document.check_drop_headers.json
}
