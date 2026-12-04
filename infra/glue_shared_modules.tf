# Python modules that the Glue jobs import, uploaded once and listed in each job's --extra-py-files.

resource "aws_s3_object" "pipeline_event_logger_module" {
  bucket = var.artifact_bucket
  key    = "${var.name_prefix}/pipeline_event_logger.py"
  source = "${path.module}/../pipeline_event_logger.py"
  etag   = filemd5("${path.module}/../pipeline_event_logger.py")
}

resource "aws_s3_object" "dataframe_catalog_check_module" {
  bucket = var.artifact_bucket
  key    = "${var.name_prefix}/dataframe_catalog_check.py"
  source = "${path.module}/../glue_jobs/dataframe_catalog_check.py"
  etag   = filemd5("${path.module}/../glue_jobs/dataframe_catalog_check.py")
}
