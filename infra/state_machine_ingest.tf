# The main state machine's first child: wait for the drop, write the manifest, check the headers.

locals {
  ingest_asl = jsondecode(templatefile("${path.module}/../state_machines/ingest.asl.json", {
    wait_for_drop_marker_alias_arn = aws_lambda_alias.wait_for_drop_marker_live.arn
    list_drop_files_arn            = aws_lambda_function.list_drop_files.arn
    check_drop_headers_job_name    = aws_glue_job.check_drop_headers.name
    drop_wait_timeout_seconds      = local.drop_wait_timeout_seconds
  }))
}

resource "aws_sfn_state_machine" "ingest" {
  name     = "${var.name_prefix}-ingest"
  role_arn = aws_iam_role.pipeline.arn

  # Each Lambda task's Retry takes no JSONata string. So it is set here, and ingest.asl.json stays
  # valid JSON.
  definition = jsonencode(merge(local.ingest_asl, {
    States = {
      for name, state in local.ingest_asl.States : name => merge(state, {
        for field, value in { Retry = local.lambda_invoke_retry } : field => value
        if startswith(try(state.Resource, ""), local.lambda_invoke_resource_prefix)
      })
    }
  }))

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
