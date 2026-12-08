data "aws_caller_identity" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id

  # The tables a run loads. Adding a vendor table is a new schemas/<name>_snapshots.yaml and a line
  # here. check-run creates the <name> table people query on the first run.
  vendor_tables = [
    "orders",
    "customers",
    "shipments",
  ]

  glue_catalog_arns = [
    "arn:aws:glue:${var.aws_region}:${local.account_id}:catalog",
    "arn:aws:glue:${var.aws_region}:${local.account_id}:database/${var.glue_database_name}",
    "arn:aws:glue:${var.aws_region}:${local.account_id}:table/${var.glue_database_name}/*",
  ]
}
