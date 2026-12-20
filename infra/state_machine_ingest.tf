# The main state machine's first child: wait for the drop, write the manifest, check the headers.

resource "aws_sfn_state_machine" "ingest" {
  name     = "${var.name_prefix}-ingest"
  role_arn = aws_iam_role.pipeline.arn

  definition = templatefile("${path.module}/../state_machines/ingest.asl.json", {
    wait_for_drop_marker_alias_arn = aws_lambda_alias.wait_for_drop_marker_live.arn
    list_drop_files_arn            = aws_lambda_function.list_drop_files.arn
    check_drop_headers_job_name    = aws_glue_job.check_drop_headers.name
    drop_wait_timeout_seconds      = local.drop_wait_timeout_seconds
  })

  logging_configuration {
    log_destination        = "${aws_cloudwatch_log_group.ingest_state_machine.arn}:*"
    include_execution_data = true
    level                  = "ERROR"
  }
}

resource "aws_cloudwatch_log_group" "ingest_state_machine" {
  name              = "/aws/vendedlogs/states/${var.name_prefix}-ingest"
  retention_in_days = var.log_retention_days
}
