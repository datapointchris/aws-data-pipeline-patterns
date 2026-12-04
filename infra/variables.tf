variable "aws_region" {
  description = "Region everything is deployed into."
  type        = string
}

variable "name_prefix" {
  description = "Prefix for every resource name, so several environments can share an account."
  type        = string
  default     = "vendor-pipeline"
}

variable "landing_bucket" {
  description = "Bucket the vendor drops gzipped CSV and the drop marker into. The pipeline only reads it."
  type        = string
}

variable "lake_bucket" {
  description = "Bucket holding the loaded tables, the run manifests, the scd2_load_stats table and the pipeline_events table."
  type        = string
}

variable "artifact_bucket" {
  description = "Bucket the Glue job scripts and their shared modules are uploaded to."
  type        = string
}

variable "scd2_source_bucket" {
  description = "Bucket holding the SCD2 tables that the compute-scd2-load-stats job reads."
  type        = string
}

variable "glue_database_name" {
  description = "Glue Catalog database holding every table this pipeline defines."
  type        = string
  default     = "vendor_pipeline"
}

variable "notification_emails" {
  description = "Addresses the run result is emailed to. Each one gets an SNS confirmation email to accept once."
  type        = list(string)
}

variable "subnet_ids" {
  description = "Private subnets the ECS load task runs in. They need a route to S3, Glue, ECR and CloudWatch Logs, by NAT or VPC endpoints."
  type        = list(string)
}

variable "security_group_ids" {
  description = "Security groups for the ECS load task. It needs outbound HTTPS only."
  type        = list(string)
}

variable "image_tag" {
  description = "Tag of the load-gz-csv-table image the task definition runs. Jenkins passes the commit it built."
  type        = string
}

variable "drop_wait_hours" {
  description = "How long the wait-for-drop-marker Lambda checks for the vendor's drop marker before failing the run."
  type        = number
  default     = 12
}

variable "max_concurrent_tables" {
  description = "Tables loaded at once. Caps the main state machine's Map and the check-loaded-partition job's concurrent runs together."
  type        = number
  default     = 3
}

variable "load_task_cpu" {
  description = "CPU units for one table's ECS load task. 1024 is one vCPU."
  type        = number
  default     = 2048
}

variable "load_task_memory" {
  description = "Memory in MiB for one table's ECS load task. Polars streams each file, so this does not grow with file size."
  type        = number
  default     = 8192
}

variable "load_task_disk_gib" {
  description = "Ephemeral disk for one table's ECS load task. It holds one file's .csv.gz and .csv at a time, plus every Parquet file of the table."
  type        = number
  default     = 100
}

variable "log_retention_days" {
  description = "Days CloudWatch keeps every log group this pipeline creates."
  type        = number
  default     = 30
}

variable "tags" {
  description = "Tags applied to every resource that accepts them."
  type        = map(string)
  default     = {}
}
