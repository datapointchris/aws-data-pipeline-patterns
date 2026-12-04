# The per-table state machine's second step, a Glue Spark job. glue_jobs/check_loaded_partition.py
# checks the partition the ECS load just wrote against the catalog, and counts its rows.

resource "aws_s3_object" "check_loaded_partition_script" {
  bucket = var.artifact_bucket
  key    = "${var.name_prefix}/check_loaded_partition.py"
  source = "${path.module}/../glue_jobs/check_loaded_partition.py"
  etag   = filemd5("${path.module}/../glue_jobs/check_loaded_partition.py")
}

resource "aws_glue_job" "check_loaded_partition" {
  name              = "${var.name_prefix}-check-loaded-partition"
  description       = "Check one table's loaded partition against the Glue Catalog, and count its rows."
  role_arn          = aws_iam_role.check_loaded_partition.arn
  glue_version      = "5.0"
  worker_type       = "G.1X"
  number_of_workers = 2
  timeout           = 30
  max_retries       = 0

  command {
    name            = "glueetl"
    python_version  = "3"
    script_location = "s3://${var.artifact_bucket}/${aws_s3_object.check_loaded_partition_script.key}"
  }

  # Every table's check runs at once, so the cap matches the main state machine's Map.
  execution_property {
    max_concurrent_runs = var.max_concurrent_tables
  }

  default_arguments = {
    "--extra-py-files" = join(",", [
      "s3://${var.artifact_bucket}/${aws_s3_object.pipeline_event_logger_module.key}",
      "s3://${var.artifact_bucket}/${aws_s3_object.dataframe_catalog_check_module.key}",
    ])
    "--glue_database"                    = aws_glue_catalog_database.pipeline.name
    "--pipeline_events_bucket"           = var.lake_bucket
    "--job-language"                     = "python"
    "--job-bookmark-option"              = "job-bookmark-disable"
    "--enable-continuous-cloudwatch-log" = "true"
  }
}

resource "aws_iam_role" "check_loaded_partition" {
  name               = "${var.name_prefix}-check-loaded-partition"
  assume_role_policy = data.aws_iam_policy_document.glue_assume.json
}

resource "aws_iam_role_policy_attachment" "check_loaded_partition_runtime" {
  role       = aws_iam_role.check_loaded_partition.name
  policy_arn = aws_iam_policy.glue_job_runtime.arn
}

resource "aws_iam_role_policy_attachment" "check_loaded_partition_pipeline_events" {
  role       = aws_iam_role.check_loaded_partition.name
  policy_arn = aws_iam_policy.write_pipeline_events.arn
}

data "aws_iam_policy_document" "check_loaded_partition" {
  statement {
    sid       = "ListLoadedPartition"
    actions   = ["s3:ListBucket"]
    resources = ["arn:aws:s3:::${var.lake_bucket}"]
    condition {
      test     = "StringLike"
      variable = "s3:prefix"
      values   = ["vendor/*"]
    }
  }

  statement {
    sid       = "ReadLoadedPartition"
    actions   = ["s3:GetObject"]
    resources = ["arn:aws:s3:::${var.lake_bucket}/vendor/*"]
  }

  statement {
    sid       = "ReadTableDefinition"
    actions   = ["glue:GetTable"]
    resources = local.glue_catalog_arns
  }
}

resource "aws_iam_role_policy" "check_loaded_partition" {
  name   = "${var.name_prefix}-check-loaded-partition"
  role   = aws_iam_role.check_loaded_partition.id
  policy = data.aws_iam_policy_document.check_loaded_partition.json
}
