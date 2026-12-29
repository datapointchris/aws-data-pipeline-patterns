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

  # The wait-for-drop-marker Lambda checks for drop_wait_hours. Its durable execution and the
  # ingest state machine's task each allow one hour more, so the Lambda fails with its own reason
  # first.
  drop_wait_timeout_seconds = (var.drop_wait_hours + 1) * 3600

  # A main execution covers the drop wait plus every table's load. A run past it ends TIMED_OUT,
  # and the EventBridge rule emails it. At the default drop_wait_hours of 12, this is 24 hours.
  load_budget_seconds  = 11 * 3600
  main_timeout_seconds = local.drop_wait_timeout_seconds + local.load_budget_seconds

  # The one Retry policy every top-level Lambda task in the main and ingest state machines takes:
  # the transient errors AWS names for a Lambda invoke, with jittered backoff. Retry takes no
  # JSONata expression, so the .asl.json files carry none. Each state machine's Terraform merges
  # this into every state whose Resource starts with lambda_invoke_resource_prefix.
  lambda_invoke_resource_prefix = "arn:aws:states:::lambda:invoke"
  lambda_invoke_retry = [
    {
      ErrorEquals = [
        "Lambda.ServiceException",
        "Lambda.AWSLambdaException",
        "Lambda.SdkClientException",
        "Lambda.TooManyRequestsException",
      ]
      IntervalSeconds = 2
      MaxAttempts     = 6
      BackoffRate     = 2
      JitterStrategy  = "FULL"
    },
  ]
}
