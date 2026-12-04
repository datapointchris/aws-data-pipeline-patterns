# The main state machine's per-table child: the ECS Polars load, then the Glue partition check.

resource "aws_sfn_state_machine" "load_table" {
  name     = "${var.name_prefix}-load-table"
  role_arn = aws_iam_role.load_table_state_machine.arn

  definition = templatefile("${path.module}/../state_machines/load_table.asl.json", {
    cluster_arn                     = aws_ecs_cluster.pipeline.arn
    task_definition_arn             = aws_ecs_task_definition.load_gz_csv_table.arn
    subnet_ids                      = join(",", var.subnet_ids)
    security_group_ids              = join(",", var.security_group_ids)
    check_loaded_partition_job_name = aws_glue_job.check_loaded_partition.name
  })

  logging_configuration {
    log_destination        = "${aws_cloudwatch_log_group.load_table_state_machine.arn}:*"
    include_execution_data = true
    level                  = "ERROR"
  }
}

resource "aws_cloudwatch_log_group" "load_table_state_machine" {
  name              = "/aws/vendedlogs/states/${var.name_prefix}-load-table"
  retention_in_days = var.log_retention_days
}

resource "aws_iam_role" "load_table_state_machine" {
  name               = "${var.name_prefix}-load-table-state-machine"
  assume_role_policy = data.aws_iam_policy_document.states_assume.json
}

resource "aws_iam_role_policy_attachment" "load_table_state_machine_logging" {
  role       = aws_iam_role.load_table_state_machine.name
  policy_arn = aws_iam_policy.state_machine_logging.arn
}

data "aws_iam_policy_document" "load_table_state_machine" {
  statement {
    sid       = "RunLoadTask"
    actions   = ["ecs:RunTask"]
    resources = ["arn:aws:ecs:${var.aws_region}:${local.account_id}:task-definition/${aws_ecs_task_definition.load_gz_csv_table.family}:*"]
  }

  # .sync polls the task, and stops it if this execution stops.
  statement {
    sid = "FollowLoadTask"
    actions = [
      "ecs:DescribeTasks",
      "ecs:StopTask",
    ]
    resources = ["arn:aws:ecs:${var.aws_region}:${local.account_id}:task/${aws_ecs_cluster.pipeline.name}/*"]
  }

  # Starting the task hands it both of its roles.
  statement {
    sid     = "PassLoadTaskRoles"
    actions = ["iam:PassRole"]
    resources = [
      aws_iam_role.load_gz_csv_table_execution.arn,
      aws_iam_role.load_gz_csv_table_task.arn,
    ]
  }

  # .sync learns that the task stopped through this managed EventBridge rule.
  statement {
    sid = "ManageLoadTaskEventsRule"
    actions = [
      "events:PutTargets",
      "events:PutRule",
      "events:DescribeRule",
    ]
    resources = ["arn:aws:events:${var.aws_region}:${local.account_id}:rule/StepFunctionsGetEventsForECSTaskRule"]
  }

  statement {
    sid = "RunCheckLoadedPartitionJob"
    actions = [
      "glue:StartJobRun",
      "glue:GetJobRun",
      "glue:GetJobRuns",
      "glue:BatchStopJobRun",
    ]
    resources = [aws_glue_job.check_loaded_partition.arn]
  }
}

resource "aws_iam_role_policy" "load_table_state_machine" {
  name   = "${var.name_prefix}-load-table-state-machine"
  role   = aws_iam_role.load_table_state_machine.id
  policy = data.aws_iam_policy_document.load_table_state_machine.json
}
