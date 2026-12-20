data "aws_caller_identity" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id

  # The tables a run loads, one for each schemas/<name>_snapshots.yaml. Adding a vendor table is
  # that one file. check-run creates the <name> table people query on the first run.
  vendor_tables = [
    for schema_file in fileset("${path.module}/../schemas", "*_snapshots.yaml") :
    trimsuffix(schema_file, "_snapshots.yaml")
  ]

  # The Python modules in shared/. Every Lambda archive and every Glue job takes them all, as do
  # the durable Lambda's bundle script and the load container, so a new module is one new file.
  shared_modules_dir = "${path.module}/../shared"
  shared_modules     = fileset(local.shared_modules_dir, "*.py")

  # The Python every Lambda runs. lambda_and_container_python_version holds it, and the durable
  # Lambda's bundle script and the load container's image read the same file.
  lambda_runtime = "python${trimspace(file("${path.module}/../lambda_and_container_python_version"))}"
}
