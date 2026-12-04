# The state machine a run starts from. Start it with no input for today's drop, or pass load_date
# and log_level to rerun an earlier date or turn on DEBUG for one run:
#
#   aws stepfunctions start-execution --state-machine-arn <main_state_machine_arn> \
#     --input '{"load_date": "2026-12-03", "log_level": "DEBUG"}'

resource "aws_sfn_state_machine" "main" {
  name     = "${var.name_prefix}-main"
  role_arn = aws_iam_role.main_state_machine.arn

  definition = templatefile("${path.module}/../state_machines/main.asl.json", {
    record_run_start_arn         = aws_lambda_function.record_run_start.arn
    check_run_arn                = aws_lambda_function.check_run.arn
    notify_run_result_arn        = aws_lambda_function.notify_run_result.arn
    ingest_state_machine_arn     = aws_sfn_state_machine.ingest.arn
    load_table_state_machine_arn = aws_sfn_state_machine.load_table.arn
    max_concurrent_tables        = var.max_concurrent_tables
  })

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

resource "aws_iam_role" "main_state_machine" {
  name               = "${var.name_prefix}-main-state-machine"
  assume_role_policy = data.aws_iam_policy_document.states_assume.json
}

resource "aws_iam_role_policy_attachment" "main_state_machine_logging" {
  role       = aws_iam_role.main_state_machine.name
  policy_arn = aws_iam_policy.state_machine_logging.arn
}

data "aws_iam_policy_document" "main_state_machine" {
  statement {
    sid     = "InvokeRunLambdas"
    actions = ["lambda:InvokeFunction"]
    resources = [
      aws_lambda_function.record_run_start.arn,
      aws_lambda_function.check_run.arn,
      aws_lambda_function.notify_run_result.arn,
    ]
  }

  statement {
    sid     = "StartChildExecutions"
    actions = ["states:StartExecution"]
    resources = [
      aws_sfn_state_machine.ingest.arn,
      aws_sfn_state_machine.load_table.arn,
    ]
  }

  # .sync polls each child execution, and stops it if this execution stops.
  statement {
    sid = "FollowChildExecutions"
    actions = [
      "states:DescribeExecution",
      "states:StopExecution",
    ]
    resources = [
      "arn:aws:states:${var.aws_region}:${local.account_id}:execution:${aws_sfn_state_machine.ingest.name}:*",
      "arn:aws:states:${var.aws_region}:${local.account_id}:execution:${aws_sfn_state_machine.load_table.name}:*",
    ]
  }

  # .sync learns that a child execution ended through this managed EventBridge rule.
  statement {
    sid = "ManageChildExecutionEventsRule"
    actions = [
      "events:PutTargets",
      "events:PutRule",
      "events:DescribeRule",
    ]
    resources = ["arn:aws:events:${var.aws_region}:${local.account_id}:rule/StepFunctionsGetEventsForStepFunctionsExecutionRule"]
  }
}

resource "aws_iam_role_policy" "main_state_machine" {
  name   = "${var.name_prefix}-main-state-machine"
  role   = aws_iam_role.main_state_machine.id
  policy = data.aws_iam_policy_document.main_state_machine.json
}
