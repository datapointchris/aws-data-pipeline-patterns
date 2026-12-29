# Python modules that the Glue jobs import, uploaded once and listed in each job's --extra-py-files.

resource "aws_s3_object" "shared_module" {
  for_each = local.shared_modules

  bucket = var.artifact_bucket
  key    = "${var.name_prefix}/${each.value}"
  source = "${local.shared_modules_dir}/${each.value}"
  etag   = filemd5("${local.shared_modules_dir}/${each.value}")
}

# Keep the logger's and the catalog check's objects in place. Without these, the plan deletes
# each old address while it creates the new one at the same key, and the delete can land last.
moved {
  from = aws_s3_object.pipeline_event_logger_module
  to   = aws_s3_object.shared_module["pipeline_event_logger.py"]
}

moved {
  from = aws_s3_object.dataframe_catalog_check_module
  to   = aws_s3_object.shared_module["dataframe_catalog_check.py"]
}

locals {
  shared_module_uris = [for module in aws_s3_object.shared_module : "s3://${var.artifact_bucket}/${module.key}"]
}
