# The main state machine's per-table child: the ECS Polars load, then the Glue partition check.

resource "aws_sfn_state_machine" "load_table" {
  name     = "${var.name_prefix}-load-table"
  role_arn = aws_iam_role.pipeline.arn

  definition = templatefile("${path.module}/../state_machines/load_table.asl.json", {
    cluster_arn                     = aws_ecs_cluster.pipeline.arn
    task_definition_arn             = aws_ecs_task_definition.load_gz_csv_table.arn
    container_name                  = local.load_gz_csv_table_container_name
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
