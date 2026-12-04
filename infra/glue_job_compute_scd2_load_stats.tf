# A Glue Spark job that runs on its own, outside the state machines. glue_jobs/compute_scd2_load_stats.py
# appends one row per load to the scd2_load_stats table. Start it with the SCD2 table to measure:
#
#   aws glue start-job-run --job-name <name_prefix>-compute-scd2-load-stats --arguments '{
#     "--scd2_database": "warehouse", "--scd2_table": "customers_scd2",
#     "--business_key_columns": "customer_id", "--snapshot_date": "2026-12-04"}'
#
# --run_id and --log_level are optional, as on every job here.

resource "aws_s3_object" "compute_scd2_load_stats_script" {
  bucket = var.artifact_bucket
  key    = "${var.name_prefix}/compute_scd2_load_stats.py"
  source = "${path.module}/../glue_jobs/compute_scd2_load_stats.py"
  etag   = filemd5("${path.module}/../glue_jobs/compute_scd2_load_stats.py")
}

resource "aws_glue_job" "compute_scd2_load_stats" {
  name              = "${var.name_prefix}-compute-scd2-load-stats"
  description       = "Append one load's SCD2 change counts to the scd2_load_stats table."
  role_arn          = aws_iam_role.compute_scd2_load_stats.arn
  glue_version      = "5.0"
  worker_type       = "G.1X"
  number_of_workers = 2
  timeout           = 60
  max_retries       = 0

  command {
    name            = "glueetl"
    python_version  = "3"
    script_location = "s3://${var.artifact_bucket}/${aws_s3_object.compute_scd2_load_stats_script.key}"
  }

  default_arguments = {
    "--extra-py-files" = join(",", [
      "s3://${var.artifact_bucket}/${aws_s3_object.pipeline_event_logger_module.key}",
      "s3://${var.artifact_bucket}/${aws_s3_object.dataframe_catalog_check_module.key}",
    ])
    "--stats_database"                   = aws_glue_catalog_database.pipeline.name
    "--stats_table"                      = aws_glue_catalog_table.scd2_load_stats.name
    "--pipeline_events_bucket"           = var.lake_bucket
    "--job-language"                     = "python"
    "--job-bookmark-option"              = "job-bookmark-disable"
    "--enable-continuous-cloudwatch-log" = "true"
  }
}

resource "aws_iam_role" "compute_scd2_load_stats" {
  name               = "${var.name_prefix}-compute-scd2-load-stats"
  assume_role_policy = data.aws_iam_policy_document.glue_assume.json
}

resource "aws_iam_role_policy_attachment" "compute_scd2_load_stats_runtime" {
  role       = aws_iam_role.compute_scd2_load_stats.name
  policy_arn = aws_iam_policy.glue_job_runtime.arn
}

resource "aws_iam_role_policy_attachment" "compute_scd2_load_stats_pipeline_events" {
  role       = aws_iam_role.compute_scd2_load_stats.name
  policy_arn = aws_iam_policy.write_pipeline_events.arn
}

data "aws_iam_policy_document" "compute_scd2_load_stats" {
  # The SCD2 tables live in other databases, so the job may read any table definition. It may
  # change none.
  statement {
    sid = "ReadScd2TableDefinitions"
    actions = [
      "glue:GetDatabase",
      "glue:GetTable",
      "glue:GetPartitions",
    ]
    resources = [
      "arn:aws:glue:${var.aws_region}:${local.account_id}:catalog",
      "arn:aws:glue:${var.aws_region}:${local.account_id}:database/*",
      "arn:aws:glue:${var.aws_region}:${local.account_id}:table/*/*",
    ]
  }

  statement {
    sid       = "ListScd2Data"
    actions   = ["s3:ListBucket"]
    resources = ["arn:aws:s3:::${var.scd2_source_bucket}"]
  }

  statement {
    sid       = "ReadScd2Data"
    actions   = ["s3:GetObject"]
    resources = ["arn:aws:s3:::${var.scd2_source_bucket}/*"]
  }

  statement {
    sid       = "AppendLoadStats"
    actions   = ["s3:PutObject"]
    resources = ["arn:aws:s3:::${var.lake_bucket}/scd2_load_stats/*"]
  }
}

resource "aws_iam_role_policy" "compute_scd2_load_stats" {
  name   = "${var.name_prefix}-compute-scd2-load-stats"
  role   = aws_iam_role.compute_scd2_load_stats.id
  policy = data.aws_iam_policy_document.compute_scd2_load_stats.json
}
