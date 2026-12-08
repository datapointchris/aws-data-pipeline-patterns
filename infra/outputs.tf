output "main_state_machine_arn" {
  description = "Start a run here."
  value       = aws_sfn_state_machine.main.arn
}

output "load_gz_csv_table_repository_url" {
  description = "Jenkins pushes the load-gz-csv-table image here, tagged with the commit it built."
  value       = aws_ecr_repository.load_gz_csv_table.repository_url
}

output "glue_database" {
  description = "Database holding pipeline_events, scd2_load_stats and the vendor tables. Query it from Athena."
  value       = aws_glue_catalog_database.pipeline.name
}

output "lake_bucket" {
  description = "Bucket the Glue tables read. apply_glue_tables.py fills it into schemas/."
  value       = var.lake_bucket
}

output "lambda_function_names" {
  description = "Each Lambda's name, for finding its log group."
  value = {
    record_run_start     = aws_lambda_function.record_run_start.function_name
    wait_for_drop_marker = aws_lambda_function.wait_for_drop_marker.function_name
    list_drop_files      = aws_lambda_function.list_drop_files.function_name
    check_run            = aws_lambda_function.check_run.function_name
    notify_run_result    = aws_lambda_function.notify_run_result.function_name
  }
}

output "glue_job_names" {
  description = "Each Glue job's name. compute_scd2_load_stats is started by hand, outside the state machines."
  value = {
    check_drop_headers      = aws_glue_job.check_drop_headers.name
    check_loaded_partition  = aws_glue_job.check_loaded_partition.name
    compute_scd2_load_stats = aws_glue_job.compute_scd2_load_stats.name
  }
}
