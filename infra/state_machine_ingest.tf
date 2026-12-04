# The main state machine's first child: wait for the drop, write the manifest, check the headers.

resource "aws_sfn_state_machine" "ingest" {
  name     = "${var.name_prefix}-ingest"
  role_arn = aws_iam_role.ingest_state_machine.arn

  definition = templatefile("${path.module}/../state_machines/ingest.asl.json", {
    wait_for_drop_marker_alias_arn = aws_lambda_alias.wait_for_drop_marker_live.arn
    list_drop_files_arn            = aws_lambda_function.list_drop_files.arn
    check_drop_headers_job_name    = aws_glue_job.check_drop_headers.name
    # One hour past the Lambda's own wait, so the Lambda fails the task with its reason first.
    drop_wait_timeout_seconds = (var.drop_wait_hours + 1) * 3600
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

resource "aws_iam_role" "ingest_state_machine" {
  name               = "${var.name_prefix}-ingest-state-machine"
  assume_role_policy = data.aws_iam_policy_document.states_assume.json
}

resource "aws_iam_role_policy_attachment" "ingest_state_machine_logging" {
  role       = aws_iam_role.ingest_state_machine.name
  policy_arn = aws_iam_policy.state_machine_logging.arn
}

data "aws_iam_policy_document" "ingest_state_machine" {
  statement {
    sid     = "InvokeIngestLambdas"
    actions = ["lambda:InvokeFunction"]
    resources = [
      aws_lambda_alias.wait_for_drop_marker_live.arn,
      aws_lambda_function.list_drop_files.arn,
    ]
  }

  statement {
    sid = "RunCheckDropHeadersJob"
    actions = [
      "glue:StartJobRun",
      "glue:GetJobRun",
      "glue:GetJobRuns",
      "glue:BatchStopJobRun",
    ]
    resources = [aws_glue_job.check_drop_headers.arn]
  }
}

resource "aws_iam_role_policy" "ingest_state_machine" {
  name   = "${var.name_prefix}-ingest-state-machine"
  role   = aws_iam_role.ingest_state_machine.id
  policy = data.aws_iam_policy_document.ingest_state_machine.json
}
