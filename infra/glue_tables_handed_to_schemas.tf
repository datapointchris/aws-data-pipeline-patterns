# schemas/<name>.yaml defines each Glue table, and apply_glue_tables.py writes it. Each block below
# takes a table out of Terraform's state without deleting it from Glue. Once every environment has
# applied these blocks, this file can be deleted.

removed {
  from = aws_glue_catalog_table.pipeline_events
  lifecycle {
    destroy = false
  }
}

removed {
  from = aws_glue_catalog_table.orders
  lifecycle {
    destroy = false
  }
}

removed {
  from = aws_glue_catalog_table.customers
  lifecycle {
    destroy = false
  }
}

removed {
  from = aws_glue_catalog_table.shipments
  lifecycle {
    destroy = false
  }
}

removed {
  from = aws_glue_catalog_table.scd2_load_stats
  lifecycle {
    destroy = false
  }
}
