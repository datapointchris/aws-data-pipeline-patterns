# The pipeline_events table: one row per PipelineEventLogger call that reached S3.
#
# pipeline_event_logger.py writes one JSON object per event to
#   s3://<lake_bucket>/pipeline_events/event_date=<YYYY-MM-DD>/<run_id>/<event_id>.json
# and this table reads them. Athena reads the <run_id>/ folders under each date as part of it.
#
# Partition projection computes the event_date partitions from the range below, so nothing ever
# registers a partition. A day's events are queryable the moment they land. Filter on event_date
# in every query, or Athena lists every day in the range.
#
# The JSON SerDe reads columns by name. Adding a column is safe, because older objects read it as
# null. Renaming or retyping one breaks the older objects, so that change also raises
# PIPELINE_EVENTS_SCHEMA_VERSION in pipeline_event_logger.py.

resource "aws_glue_catalog_table" "pipeline_events" {
  name          = "pipeline_events"
  database_name = aws_glue_catalog_database.pipeline.name
  table_type    = "EXTERNAL_TABLE"
  description   = "Every event the pipeline's Lambdas, Glue jobs and containers logged, keyed by run_id."

  parameters = {
    EXTERNAL                              = "TRUE"
    classification                        = "json"
    "projection.enabled"                  = "true"
    "projection.event_date.type"          = "date"
    "projection.event_date.format"        = "yyyy-MM-dd"
    "projection.event_date.range"         = "2026-01-01,NOW"
    "projection.event_date.interval"      = "1"
    "projection.event_date.interval.unit" = "DAYS"
    # $${event_date} writes a literal ${event_date}, which Athena fills in at query time.
    "storage.location.template" = "s3://${var.lake_bucket}/pipeline_events/event_date=$${event_date}/"
  }

  partition_keys {
    name    = "event_date"
    type    = "string"
    comment = "UTC date the event was logged, as YYYY-MM-DD."
  }

  storage_descriptor {
    location      = "s3://${var.lake_bucket}/pipeline_events/"
    input_format  = "org.apache.hadoop.mapred.TextInputFormat"
    output_format = "org.apache.hadoop.hive.ql.io.HiveIgnoreKeyTextOutputFormat"

    ser_de_info {
      serialization_library = "org.openx.data.jsonserde.JsonSerDe"
    }

    columns {
      name    = "event_id"
      type    = "string"
      comment = "A UUID, and the object's file name."
    }
    columns {
      name    = "event_ts"
      type    = "timestamp"
      comment = "UTC time the event was logged, to the millisecond."
    }
    columns {
      name    = "schema_version"
      type    = "int"
      comment = "PIPELINE_EVENTS_SCHEMA_VERSION of the logger that wrote the event."
    }
    columns {
      name    = "run_id"
      type    = "string"
      comment = "The main execution's name, shared by every event of one run. standalone-<uuid> for a job started on its own."
    }
    columns {
      name    = "component_name"
      type    = "string"
      comment = "The Lambda, Glue job or container that logged the event, such as load-gz-csv-table."
    }
    columns {
      name    = "level"
      type    = "string"
      comment = "DEBUG, INFO, WARNING or ERROR."
    }
    columns {
      name    = "message"
      type    = "string"
      comment = "What happened, in a few words that stay the same across runs."
    }
    columns {
      name    = "attributes"
      type    = "string"
      comment = "The call's keyword arguments as a JSON object. Read one with json_extract_scalar(attributes, '$.rows')."
    }
    columns {
      name    = "exception_type"
      type    = "string"
      comment = "Set by pipeline_logger.exception: the exception's class name, such as ValueError."
    }
    columns {
      name    = "exception_location"
      type    = "string"
      comment = "Set by pipeline_logger.exception: the raising line, as file.py:88 in function. The traceback is in CloudWatch."
    }
  }

  lifecycle {
    prevent_destroy = true
  }
}
