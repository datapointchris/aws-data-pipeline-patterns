# The per-table state machine's first step: containers/load_gz_csv_table runs as one Fargate task
# per table. Jenkins builds the image and pushes it to this repository, tagged with the commit.

locals {
  # The container's name in the task definition. The load_table state machine's override names
  # the container by it, so it reaches that file through templatefile.
  load_gz_csv_table_container_name = "load-gz-csv-table"
}

resource "aws_ecr_repository" "load_gz_csv_table" {
  name                 = "${var.name_prefix}/load-gz-csv-table"
  image_tag_mutability = "IMMUTABLE"

  image_scanning_configuration {
    scan_on_push = true
  }
}

resource "aws_ecs_cluster" "pipeline" {
  name = var.name_prefix
}

resource "aws_cloudwatch_log_group" "load_gz_csv_table" {
  name              = "/ecs/${var.name_prefix}/load-gz-csv-table"
  retention_in_days = var.log_retention_days
}

resource "aws_ecs_task_definition" "load_gz_csv_table" {
  family                   = "${var.name_prefix}-load-gz-csv-table"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = var.load_task_cpu
  memory                   = var.load_task_memory
  execution_role_arn       = aws_iam_role.pipeline.arn
  task_role_arn            = aws_iam_role.pipeline.arn

  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "X86_64"
  }

  # The task writes each file's .csv.gz, .csv and .parquet under /tmp, which sits on this disk.
  ephemeral_storage {
    size_in_gib = var.load_task_disk_gib
  }

  # RUN_ID, LOG_LEVEL, TABLE, LOAD_DATE and MANIFEST_KEY change every run, so the per-table state
  # machine passes them as container overrides. The values set here are the same for every run.
  container_definitions = jsonencode([
    {
      name      = local.load_gz_csv_table_container_name
      image     = "${aws_ecr_repository.load_gz_csv_table.repository_url}:${var.image_tag}"
      essential = true
      environment = [
        { name = "BUCKET", value = var.bucket },
        { name = "GLUE_DATABASE", value = aws_glue_catalog_database.pipeline.name },
        { name = "PIPELINE_EVENTS_BUCKET", value = var.bucket },
      ]
      logConfiguration = {
        logDriver = "awslogs"
        options = {
          "awslogs-group"         = aws_cloudwatch_log_group.load_gz_csv_table.name
          "awslogs-region"        = var.aws_region
          "awslogs-stream-prefix" = "load"
        }
      }
    }
  ])
}
