data "aws_caller_identity" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id

  # The tables a run loads, one for each schemas/<name>_snapshots.yaml. Adding a vendor table is
  # that one file. check-run creates the <name> table people query on the first run.
  vendor_tables = [
    for schema_file in fileset("${path.module}/../schemas", "*_snapshots.yaml") :
    trimsuffix(schema_file, "_snapshots.yaml")
  ]
}
