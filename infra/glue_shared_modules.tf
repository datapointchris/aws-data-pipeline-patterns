# Python modules that the Glue jobs import, uploaded once and listed in each job's --extra-py-files.

resource "aws_s3_object" "shared_module" {
  for_each = local.shared_modules

  bucket = var.artifact_bucket
  key    = "${var.name_prefix}/${each.value}"
  source = "${local.shared_modules_dir}/${each.value}"
  etag   = filemd5("${local.shared_modules_dir}/${each.value}")
}

# Keeps the logger's object in place. Without it, the plan deletes the old address while it
# creates the new one at the same key, and the delete can land last.
moved {
  from = aws_s3_object.pipeline_event_logger_module
  to   = aws_s3_object.shared_module["pipeline_event_logger.py"]
}

resource "aws_s3_object" "dataframe_catalog_check_module" {
  bucket = var.artifact_bucket
  key    = "${var.name_prefix}/dataframe_catalog_check.py"
  source = "${path.module}/../glue_jobs/dataframe_catalog_check.py"
  etag   = filemd5("${path.module}/../glue_jobs/dataframe_catalog_check.py")
}

locals {
  shared_module_uris = [for module in aws_s3_object.shared_module : "s3://${var.artifact_bucket}/${module.key}"]
}
