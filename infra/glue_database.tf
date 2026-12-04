resource "aws_glue_catalog_database" "pipeline" {
  name        = var.glue_database_name
  description = "Every table the vendor pipeline defines: the loaded vendor tables, pipeline_events and scd2_load_stats."
}
