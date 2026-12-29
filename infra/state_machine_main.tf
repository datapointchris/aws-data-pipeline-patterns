# The state machine a run starts from. Start it with no input for today's drop, or pass load_date
# and log_level to rerun an earlier date or turn on DEBUG for one run:
#
#   aws stepfunctions start-execution --state-machine-arn <main_state_machine_arn> \
#     --input '{"load_date": "2026-12-03", "log_level": "DEBUG"}'

locals {
  main_asl = jsondecode(templatefile("${path.module}/../state_machines/main.asl.json", {
    record_run_start_arn         = aws_lambda_function.record_run_start.arn
    check_run_arn                = aws_lambda_function.check_run.arn
    notify_run_result_arn        = aws_lambda_function.notify_run_result.arn
    ingest_state_machine_arn     = aws_sfn_state_machine.ingest.arn
    load_table_state_machine_arn = aws_sfn_state_machine.load_table.arn
    max_concurrent_tables        = var.max_concurrent_tables
  }))
}

resource "aws_sfn_state_machine" "main" {
  name     = "${var.name_prefix}-main"
  role_arn = aws_iam_role.pipeline.arn

  # The top-level TimeoutSeconds and each Lambda task's Retry take no JSONata string. So they are
  # set here, and main.asl.json stays valid JSON.
  definition = jsonencode(merge(local.main_asl, {
    TimeoutSeconds = local.main_timeout_seconds
    States = {
      for name, state in local.main_asl.States : name => merge(state, {
        for field, value in { Retry = local.lambda_invoke_retry } : field => value
        if startswith(try(state.Resource, ""), local.lambda_invoke_resource_prefix)
      })
    }
  }))

  logging_configuration {
    log_destination        = "${aws_cloudwatch_log_group.main_state_machine.arn}:*"
    include_execution_data = true
    level                  = "ERROR"
  }
}

# Step Functions log groups go under /aws/vendedlogs/, so they share one CloudWatch Logs resource
# policy rather than each adding to it.
resource "aws_cloudwatch_log_group" "main_state_machine" {
  name              = "/aws/vendedlogs/states/${var.name_prefix}-main"
  retention_in_days = var.log_retention_days
}
