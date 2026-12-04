# The orders vendor table. The load-gz-csv-table container writes one load_date partition per run.
#
# These columns are the contract for the vendor's orders files. The check-drop-headers job and the
# container both read them from the catalog and fail on any file whose header differs.
# Every column is a string, so a value like N/A or a leading zero survives the load.

resource "aws_glue_catalog_table" "orders" {
  name          = "orders"
  database_name = aws_glue_catalog_database.pipeline.name
  table_type    = "EXTERNAL_TABLE"
  description   = "The vendor's orders, as delivered, one partition per load."

  parameters = {
    EXTERNAL                             = "TRUE"
    classification                       = "parquet"
    "projection.enabled"                 = "true"
    "projection.load_date.type"          = "date"
    "projection.load_date.format"        = "yyyy-MM-dd"
    "projection.load_date.range"         = "2026-01-01,NOW"
    "projection.load_date.interval"      = "1"
    "projection.load_date.interval.unit" = "DAYS"
    "storage.location.template"          = "s3://${var.lake_bucket}/vendor/orders/load_date=$${load_date}/"
  }

  partition_keys {
    name = "load_date"
    type = "string"
  }

  storage_descriptor {
    location      = "s3://${var.lake_bucket}/vendor/orders/"
    input_format  = local.parquet_input_format
    output_format = local.parquet_output_format

    ser_de_info {
      serialization_library = local.parquet_serde
    }

    columns {
      name = "order_id"
      type = "string"
    }
    columns {
      name = "customer_id"
      type = "string"
    }
    columns {
      name = "order_date"
      type = "string"
    }
    columns {
      name = "status"
      type = "string"
    }
    columns {
      name = "total_amount"
      type = "string"
    }
  }

  lifecycle {
    prevent_destroy = true
  }
}
