data "aws_caller_identity" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id

  # The tables a run loads. Adding a vendor table is a new glue_table_<name>.tf and a line here.
  vendor_tables = [
    aws_glue_catalog_table.orders.name,
    aws_glue_catalog_table.customers.name,
    aws_glue_catalog_table.shipments.name,
  ]

  glue_catalog_arns = [
    "arn:aws:glue:${var.aws_region}:${local.account_id}:catalog",
    "arn:aws:glue:${var.aws_region}:${local.account_id}:database/${var.glue_database_name}",
    "arn:aws:glue:${var.aws_region}:${local.account_id}:table/${var.glue_database_name}/*",
  ]

  parquet_input_format  = "org.apache.hadoop.hive.ql.io.parquet.MapredParquetInputFormat"
  parquet_output_format = "org.apache.hadoop.hive.ql.io.parquet.MapredParquetOutputFormat"
  parquet_serde         = "org.apache.hadoop.hive.ql.io.parquet.serde.ParquetHiveSerDe"
}
