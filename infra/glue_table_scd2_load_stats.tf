# The scd2_load_stats table: one row per SCD2 table per load, appended by the compute-scd2-load-stats
# Glue job in glue_jobs/compute_scd2_load_stats.py.
#
# The job compares its DataFrame with these columns before it writes, and fails on any difference.
# A change here is applied before the job that writes the new shape is deployed.

resource "aws_glue_catalog_table" "scd2_load_stats" {
  name          = "scd2_load_stats"
  database_name = aws_glue_catalog_database.pipeline.name
  table_type    = "EXTERNAL_TABLE"
  description   = "How each load changed an SCD2 table: keys new, changed, unchanged, deleted and reappeared."

  parameters = {
    EXTERNAL       = "TRUE"
    classification = "parquet"
  }

  storage_descriptor {
    location      = "s3://${var.lake_bucket}/scd2_load_stats/"
    input_format  = local.parquet_input_format
    output_format = local.parquet_output_format

    ser_de_info {
      serialization_library = local.parquet_serde
    }

    columns {
      name    = "table_name"
      type    = "string"
      comment = "The SCD2 table the row describes, as database.table."
    }
    columns {
      name    = "snapshot_date"
      type    = "date"
      comment = "The load the counts describe. Rows opened or closed on this date belong to it."
    }
    columns {
      name    = "keys_new"
      type    = "bigint"
      comment = "Business keys opened by this load and never seen before."
    }
    columns {
      name    = "keys_changed"
      type    = "bigint"
      comment = "Business keys whose open row this load closed and replaced."
    }
    columns {
      name    = "keys_unchanged"
      type    = "bigint"
      comment = "Rows opened before this load and still open after it."
    }
    columns {
      name    = "keys_deleted"
      type    = "bigint"
      comment = "Business keys whose open row this load closed with no replacement."
    }
    columns {
      name    = "keys_reappeared"
      type    = "bigint"
      comment = "Business keys opened by this load after an earlier load had closed them."
    }
    columns {
      name    = "current_rows_after"
      type    = "bigint"
      comment = "Open rows once this load is applied."
    }
    columns {
      name    = "history_rows_after"
      type    = "bigint"
      comment = "Every row opened on or before this load, open or closed."
    }
    columns {
      name    = "computed_ts"
      type    = "timestamp"
      comment = "UTC time the job computed the row."
    }
  }

  lifecycle {
    prevent_destroy = true
  }
}
