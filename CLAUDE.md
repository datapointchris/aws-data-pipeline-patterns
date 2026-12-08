# aws-data-pipeline-patterns

The README carries the design and the reasons for it. Read the section that covers a component
before changing it.

## Build only what the request names

The default is to add nothing beyond the request. Each extra is work that the user then has to
review and remove.

- Do not add Terraform, checks, tests, CI or Jenkins stages, or other extras that the request did
  not name.
- When the request needs something that it did not name, ask before adding it.

## Where a change goes

```text
pipeline_event_logger.py         the logger. Python 3.9, because the Glue Python shell job imports it
lambdas/                         one handler per file. the durable one is bundled by its script
glue_jobs/                       Glue scripts, plus dataframe_catalog_check.py, which two jobs share
containers/load_gz_csv_table/    the Polars load. built from the repository root
state_machines/                  ASL in JSONata, templated by infra/state_machine_<name>.tf
schemas/                         one Glue TableInput per table, applied by apply_glue_tables.py
apply_glue_tables.py             makes each Glue table match its file in schemas/
infra/                           one file per job, Lambda, state machine and topic
tests/                           runs without AWS
```

- A new table is a new `schemas/<name>.yaml`, applied by `apply_glue_tables.py`. No table is
  defined in `infra/`. A vendor table also goes in `vendor_tables` in `infra/locals.tf`.
- A new component creates its clients and its `PipelineEventLogger` in its handler or `main`, never
  at module level, and passes them down.
- A component's Terraform holds its own role in its own file. Shared policies are in
  `infra/iam_shared_policies.tf`.
- Templated values in an `.asl.json` sit inside JSON strings, as `"{% ${name} %}"` or
  `$split('${name}', ',')`. The file then stays valid JSON for the `check-json` hook.

## These decisions hold until their README section changes

The README section named beside each one argues it.

- No job role gets `glue:CreateTable`, `glue:UpdateTable` or `AWSGlueServiceRole`. See "`schemas/`
  holds every table, and no job may create or change one".
- The catalog is the only column list. No job keeps its own. See the same section.
- No `Catch` for failure email. See "A failure emails from EventBridge, because no Catch sees every
  way a run ends".
- The pipeline_events table holds an exception's type and location, never its message. See
  "`PipelineEventLogger` writes each line to stdout and to an Athena table".
- Every vendor column stays a string. See "The ECS load streams each file through Polars on one
  Fargate task per table".
- `wait_for_drop_marker.handler` returns the task token when the marker is found, when the hours
  run out, and when the wait raises. A failure before the wait or in a token step returns none. See
  "The durable Lambda waits for hours behind a task token".

## Python versions

`pipeline_event_logger.py` and `glue_jobs/check_drop_headers.py` run on Python 3.9. Ruff checks them
at 3.9 through `per-file-target-version`. To run the logger's tests there:

```bash
uv run --no-project --python 3.9 --with pytest python -m pytest -p no:cacheprovider tests/test_pipeline_event_logger.py
```

The Glue Spark jobs run Glue 5.0's Python 3.11. The Lambdas and the container run 3.13.

## Tests

```bash
task setup
task test
task lint
```
