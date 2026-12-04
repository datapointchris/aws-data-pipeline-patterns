# The per-table state machine's first step: containers/load_gz_csv_table runs as one Fargate task
# per table. Jenkins builds the image and pushes it to this repository, tagged with the commit.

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
  execution_role_arn       = aws_iam_role.load_gz_csv_table_execution.arn
  task_role_arn            = aws_iam_role.load_gz_csv_table_task.arn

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
      name      = "load-gz-csv-table"
      image     = "${aws_ecr_repository.load_gz_csv_table.repository_url}:${var.image_tag}"
      essential = true
      environment = [
        { name = "LAKE_BUCKET", value = var.lake_bucket },
        { name = "GLUE_DATABASE", value = aws_glue_catalog_database.pipeline.name },
        { name = "PIPELINE_EVENTS_BUCKET", value = var.lake_bucket },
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


# ---------------------------------------------------------------- execution role

# ECS itself uses this role to pull the image and write the container's stdout to the log group.
resource "aws_iam_role" "load_gz_csv_table_execution" {
  name               = "${var.name_prefix}-load-gz-csv-table-execution"
  assume_role_policy = data.aws_iam_policy_document.ecs_tasks_assume.json
}

resource "aws_iam_role_policy_attachment" "load_gz_csv_table_execution" {
  role       = aws_iam_role.load_gz_csv_table_execution.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}


# ---------------------------------------------------------------- task role

# The container's own code runs with this role.
resource "aws_iam_role" "load_gz_csv_table_task" {
  name               = "${var.name_prefix}-load-gz-csv-table-task"
  assume_role_policy = data.aws_iam_policy_document.ecs_tasks_assume.json
}

resource "aws_iam_role_policy_attachment" "load_gz_csv_table_task_pipeline_events" {
  role       = aws_iam_role.load_gz_csv_table_task.name
  policy_arn = aws_iam_policy.write_pipeline_events.arn
}

data "aws_iam_policy_document" "load_gz_csv_table_task" {
  statement {
    sid       = "ReadManifest"
    actions   = ["s3:GetObject"]
    resources = ["arn:aws:s3:::${var.lake_bucket}/pipeline_manifests/*"]
  }

  statement {
    sid       = "ReadVendorFiles"
    actions   = ["s3:GetObject"]
    resources = ["arn:aws:s3:::${var.landing_bucket}/vendor/*"]
  }

  statement {
    sid       = "ListLoadedPartition"
    actions   = ["s3:ListBucket"]
    resources = ["arn:aws:s3:::${var.lake_bucket}"]
    condition {
      test     = "StringLike"
      variable = "s3:prefix"
      values   = ["vendor/*"]
    }
  }

  # Replacing a partition deletes its old files, then uploads the new ones.
  statement {
    sid = "ReplaceLoadedPartition"
    actions = [
      "s3:PutObject",
      "s3:DeleteObject",
      "s3:AbortMultipartUpload",
    ]
    resources = ["arn:aws:s3:::${var.lake_bucket}/vendor/*"]
  }

  statement {
    sid       = "ReadTableDefinition"
    actions   = ["glue:GetTable"]
    resources = local.glue_catalog_arns
  }
}

resource "aws_iam_role_policy" "load_gz_csv_table_task" {
  name   = "${var.name_prefix}-load-gz-csv-table-task"
  role   = aws_iam_role.load_gz_csv_table_task.id
  policy = data.aws_iam_policy_document.load_gz_csv_table_task.json
}
