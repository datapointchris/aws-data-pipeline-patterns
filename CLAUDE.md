# aws-data-pipeline-patterns

The README carries the design and the reasons for it.

## Build only what the request names

The default is to add nothing beyond the request. Each extra is work that the user then has to
review and remove.

- Do not add Terraform, checks, tests, CI or Jenkins stages, or other extras that the request did
  not name.
- When the request needs something that it did not name, ask before adding it.

## Where a change goes

```text
shared/                          modules every package takes whole. a new one is a new file here
  pipeline_event_logger.py       the logger. Python 3.9, because the Glue Python shell job imports it
  glue_table_location.py         names and reads <table>_snapshots, finds a load's folder, and points <table> at it. Python 3.9
  csv_header_catalog_comparison.py  compares a file's header with the catalog, for the header check and the load. Python 3.9
  dataframe_catalog_check.py     compares a Spark DataFrame with its catalog table, for the two Spark jobs. Python 3.9
lambdas/                         one handler per file. the durable one is bundled by its script
glue_jobs/                       Glue scripts
containers/load_gz_csv_table/    the Polars load. built from the repository root
state_machines/                  ASL in JSONata, templated by infra/state_machine_<name>.tf
schemas/                         one Glue TableInput per table, applied by apply_glue_tables.py
apply_glue_tables.py             makes each Glue table match its file in schemas/
infra/                           one file per job, Lambda, state machine and topic
tests/                           runs without AWS
```

- A new table is a new `schemas/<name>.yaml`, applied by `apply_glue_tables.py`. A vendor table is
  `schemas/<name>_snapshots.yaml` alone. `vendor_tables` in `infra/locals.tf` reads it. The
  `<name>` table is not in `schemas/`. `lambdas/check_run.py` creates and moves it.
- Every component runs as the one role in `infra/iam_role.tf`. A new permission is a statement in
  its policy there.
- Templated values in an `.asl.json` sit inside JSON strings, as `"{% ${name} %}"` or
  `$split('${name}', ',')`. The file then stays valid JSON for the `check-json` hook. A field that
  takes no expression, such as the top-level `TimeoutSeconds` or a Lambda task's `Retry`, is merged
  in by the state machine's Terraform after `jsondecode`.

## Python versions

`glue_jobs/check_drop_headers.py` and every module in `shared/` run on Python 3.9. Ruff checks them
at 3.9 through `per-file-target-version`. To run the logger's tests there:

```bash
uv run --no-project --python 3.9 --with pytest python -m pytest -p no:cacheprovider tests/test_pipeline_event_logger.py
```

The Glue Spark jobs run Glue 5.0's Python 3.11. The Lambdas and the container run the version in
`lambda_and_container_python_version`. Every Lambda's runtime, the durable Lambda's bundle and the
container's base image read that file, so a version change is that one line.

## Tests

```bash
task setup
task test
task lint
```
