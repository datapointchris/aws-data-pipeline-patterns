# aws-data-pipeline-patterns

Patterns for AWS data pipelines that can be followed from one id. It holds three pieces:

- `PipelineEventLogger` writes every log line to stdout and to an Athena table keyed by `run_id`.
  It works the same from a Lambda, a Glue job and a container.
- Every Glue table's columns are in one file in `schemas/`, and one command makes the catalog
  match the files. Each vendor table keeps every load in `<table>_snapshots`, and each run points
  `<table>` at its newest load.
- A worked Step Functions pipeline uses both. It runs Lambda, a durable Lambda, a Glue Python shell
  job, a Glue Spark job, and an ECS task that loads gzipped CSV into Parquet with Polars.

```text
shared/                          modules every Lambda, Glue job and the container is packaged with
  pipeline_event_logger.py       the logger every component imports
  glue_table_location.py         points a current table at the newest load of its snapshots table
  csv_header_catalog_comparison.py  the one header comparison, for the header check and the load
  dataframe_catalog_check.py     the DataFrame-against-catalog check the Spark jobs run before trusting their data
lambdas/                         one file per Lambda, plus the durable Lambda's bundle script
glue_jobs/                       the Glue job scripts
containers/load_gz_csv_table/    the Polars load, its Dockerfile and requirements
state_machines/                  the three state machines' definitions, templated by infra/
schemas/                         one Glue table per file, in the shape of Glue's TableInput
apply_glue_tables.py             makes each Glue table match its file in schemas/
infra/                           Terraform: one file per job, Lambda and state machine
tests/                           runs without AWS
Jenkinsfile                      test, plan, apply, apply the tables, push the image
```

## Every component carries the main execution's name as its run_id

```mermaid
graph TD
    start([start main]) --> record[RecordRunStart<br/>Lambda]
    record --> ingest[[ingest state machine]]
    ingest --> wait[WaitForDropMarker<br/>durable Lambda, task token]
    wait --> list[ListDropFiles<br/>Lambda, writes the manifest]
    list --> headers[CheckDropHeaders<br/>Glue Python shell]
    headers --> map{{LoadTables<br/>Map over tables}}
    map --> load[[load_table state machine, one per table]]
    load --> polars[LoadGzCsvTable<br/>ECS Fargate, Polars]
    polars --> partition[CheckLoadedPartition<br/>Glue Spark]
    partition --> check[CheckRun<br/>Lambda, points each current table]
    check --> notify[NotifyRunResult<br/>Lambda, emails the summary]
    main_failed([main ends FAILED, TIMED_OUT or ABORTED]) -->|EventBridge rule| notify
```

The main execution's name becomes the `run_id`. `RecordRunStart` returns it with `load_date`,
`log_level` and the table list. Every later state reads them from that one result.

| Component | How it receives `run_id` |
| --- | --- |
| Child state machine | Its execution `Name` is the `run_id`, or `<run_id>-<table>`, and its `Input` carries `run_id` |
| Lambda | The invoke payload's `run_id` |
| Glue job | The `--run_id` job argument |
| ECS task | The `RUN_ID` environment variable, set as a container override |

Start a run for today, or pass `load_date` and `log_level` to rerun a day or turn on DEBUG for one
run:

```bash
aws stepfunctions start-execution --state-machine-arn "$(terraform -chdir=infra output -raw main_state_machine_arn)" \
  --input '{"load_date": "2026-12-03", "log_level": "DEBUG"}'
```

## `PipelineEventLogger` writes each line to stdout and to an Athena table

```python
pipeline_logger = PipelineEventLogger(s3, bucket, run_id, 'load-gz-csv-table', log_level)

pipeline_logger.info('table loaded', table='orders', rows=1200)
pipeline_logger.warning('file had no rows', key=key)
try:
    load_table(...)
except Exception:
    pipeline_logger.exception('load failed', table=table)
    raise

if pipeline_logger.debug_enabled:
    pipeline_logger.debug('null counts per column', null_counts=compute_null_counts())
```

Each call writes one line to stdout. CloudWatch keeps that line:

```text
INFO run_id=a1b2c3 table loaded {"rows": 1200, "table": "orders"}
```

When a bucket is given, it also writes one JSON object to
`s3://<bucket>/pipeline_events/event_date=<YYYY-MM-DD>/<run_id>/<event_id>.json`. The
`pipeline_events` table in `schemas/pipeline_events.yaml` reads those objects.

- **Keyword arguments become the `attributes` column**, as one JSON string. An event can carry any
  field without a change to the table.
- **`exception` records the exception's type and the line that raised it.** The traceback and the
  message go to stdout only. The message often holds data, such as a customer id. A traceback in a
  column also makes the table hard to read.
- **Logging never fails the job.** With no `run_id`, the logger makes `standalone-<uuid>`, for a job
  started by hand. With no bucket, it writes stdout only. When the S3 write fails, the logger prints
  a warning. The job carries on.
- **`debug_enabled` guards work done only to log it**, such as counting nulls per column. Below the
  level, a DEBUG call writes nothing. Python still computes its arguments, though.
- **It is a class rather than a `logging.Handler`.** A handler receives attributes through `extra=`,
  which sets them on the `LogRecord`. The handler then has to know which names to copy, so a new
  attribute is dropped silently.
- **The S3 client is passed in.** Each component creates its clients in its handler or `main`, so a
  test passes a stand-in.

The module runs on Python 3.9, because the Glue Python shell job imports it. Ruff holds it to 3.9
through `per-file-target-version` in `pyproject.toml`.

Each line the logger writes opens with its level, then `run_id=<id>`, as in the sample above. So one
CloudWatch Logs Insights query over every log group finds a run's lines. A traceback from
`exception` follows on lines of its own, and those carry no `run_id`.

```text
fields @timestamp, @log, @message
| filter @message like "run_id=a1b2c3"
| sort @timestamp asc
```

## Athena reads a run from the `pipeline_events` table

```sql
-- every event of one run, from every component
SELECT event_ts, component_name, level, message, attributes
FROM vendor_pipeline.pipeline_events
WHERE event_date >= '2026-12-04' AND run_id = 'a1b2c3'
ORDER BY event_ts;

-- every exception in the last seven days
SELECT event_date, run_id, component_name, exception_type, exception_location, message
FROM vendor_pipeline.pipeline_events
WHERE event_date >= date_format(current_date - interval '7' day, '%Y-%m-%d')
  AND exception_type IS NOT NULL;

-- one attribute across runs
SELECT run_id,
       json_extract_scalar(attributes, '$.table') AS table_name,
       CAST(json_extract_scalar(attributes, '$.rows') AS bigint) AS row_count
FROM vendor_pipeline.pipeline_events
WHERE event_date >= '2026-12-01' AND message = 'table loaded';
```

Always filter on `event_date`. Partition projection turns it into a list of S3 prefixes, so a
query without it reads every day since the range starts.

## `schemas/` holds every table's columns, and `apply_glue_tables.py` makes Glue match them

Each table is one file: `schemas/<name>.yaml`. The file holds the request that Glue's
`CreateTable` and `UpdateTable` calls take. Its columns, comments and storage read in one place.
Glue receives exactly what the file says. `${DATABASE}` and `${BUCKET}` stand for the
environment's values. `${PIPELINE_EVENTS_TABLE}` is `PIPELINE_EVENTS_TABLE` in
`shared/pipeline_event_logger.py`, the name the logger writes its objects under. In a vendor file,
`${SNAPSHOTS_TABLE}` is the file's stem and `${TABLE}` is the stem without `_snapshots`, so the
file's name is the only place it names its table. Athena fills `${event_date}` and `${load_date}` at query time, so they stay
as written.

`apply_glue_tables.py` makes the catalog match the files:

```bash
uv run apply_glue_tables.py --database vendor_pipeline_dev --bucket example-dev --dry-run
uv run apply_glue_tables.py --database vendor_pipeline_dev --bucket example-dev
```

- **When a table is missing from Glue, the command creates it.**
- **When a table differs from its file, the command prints the diff.** It then replaces the table
  whole with `UpdateTable`. Glue archives each replaced version, and `aws glue get-table-versions`
  lists them.
- **The diff ignores the fields that only Glue writes**, such as `CreateTime` or `VersionId`.
  botocore's `Table` shape lists them as the fields that `TableInput` lacks. Every other field
  counts, including one set by hand, such as `Owner`.
- **Each file states the values that Glue stores by default.** When a request leaves out `Retention`
  or the `StorageDescriptor` fields `Compressed`, `NumberOfBuckets`, `SortColumns` and
  `StoredAsSubDirectories`, Glue stores `0`, `false`, `0`, `[]` and `false`. A file without them
  would differ from Glue on every run.
- **`--dry-run` prints the diffs and changes nothing.** It needs only `glue:GetTable`.
- **Deleting a file leaves its table in Glue.** Dropping a table takes a deliberate `DROP TABLE`.

In prod, the Jenkinsfile prints the table diff beside the Terraform plan, so the one approval covers
both. The Jenkinsfile applies the tables after Terraform. Terraform creates their database.

- **The jobs read each table's columns from Glue.** The header check, the Polars load and the
  partition check call `glue:GetTable` on `<table>_snapshots`. None of them holds its own list.
- **Partition projection registers no partitions.** The snapshots tables project `load_date`, and
  `pipeline_events` projects `event_date`. No job adds a partition and no crawler runs. Spark ignores
  projection, so the Spark job reads a partition by its S3 path.
- **A schema change is an apply before a deploy.** A file with a new header fails the header check
  until the table carries the new column. Add it to the table's file and run
  `apply_glue_tables.py`. The Jenkinsfile applies the tables before it pushes the image for the
  same reason.

Adding a vendor table is one file: `schemas/<name>_snapshots.yaml`. `vendor_tables` in
`infra/locals.tf` reads its names from those files. The run's table list, the Map, and `CheckRun`'s
permission to create the `<name>` table follow from that list.

## Each vendor table is `<table>_snapshots`, and `<table>` points at the newest run that passed

`customers_snapshots` holds every load, one `load_date` partition each, under
`s3://<bucket>/vendor/customers/`. Its file in `schemas/` is the only column list. The `customers`
table that people query is not in `schemas/`. It exists only in the catalog, and points at one
load's folder.

```python
# lambdas/check_run.py, once every table's partition holds Parquet
for table in event['tables']:
    point_current_table_at_load(glue, database, table, event['load_date'])

# shared/glue_table_location.py
#   copy customers_snapshots' columns, formats and SerDe, and leave out its partition projection
#   Location = customers_snapshots' storage.location.template, filled with load_date
#   create customers on the first run, update it with VersionId after
```

- **A run publishes every table at once, or none.** A failed load fails the Map, so `CheckRun`
  never runs and every current table stays on the last run that passed. This is the
  write-audit-publish pattern: the load writes, the checks audit, `CheckRun` publishes.
- **A new column reaches `customers` on the next run, not at deploy.** The load that `customers`
  points at was written before the column existed.
- **`CheckRun` is the one component that writes the catalog.** The pipeline's role allows
  `glue:CreateTable` and `glue:UpdateTable` on the current tables only. `apply_glue_tables.py`
  never touches them.

```sql
-- the newest load that passed
SELECT * FROM vendor_pipeline.customers;

-- any earlier load
SELECT * FROM vendor_pipeline.customers_snapshots WHERE load_date = '2026-12-03';
```

## A failure emails from EventBridge, because no Catch sees every way a run ends

`infra/eventbridge_main_run_failed.tf` sends every main execution that ends `FAILED`, `TIMED_OUT`
or `ABORTED` to the notify Lambda. A run that succeeds reaches the notify Lambda as its last state.

A `Catch` would miss three of those endings:

- A `Catch` covers only the states it wraps.
- It never runs when the execution times out, or when someone stops it.
- `States.ALL` does not match `States.Runtime`, such as a JSONata expression that fails.

The rule matches the main state machine only. A child's failure fails main too, so matching the
children would email one failure twice.

The email lists the run's warnings and errors, the count of events per component, the Athena
query for the whole run, and a link to the execution in the console.

## The durable Lambda waits for hours behind a task token

The vendor writes `s3://<landing>/drop_complete/<load_date>` once a drop is complete.
`lambdas/wait_for_drop_marker.py` checks for it every ten minutes, for up to `drop_wait_hours`.
Between checks the execution is suspended, and nothing is billed.

```text
ingest: WaitForDropMarker
  lambda:invoke.waitForTaskToken, InvocationType Event, on the live alias
  payload: task_token, run_id, load_date, log_level
  TimeoutSeconds: drop_wait_hours + 1 hour

wait_for_drop_marker.handler
  wait_for_condition(check_for_drop_marker, next_check)    # suspends between checks
  marker found    -> SendTaskSuccess(task_token)
  hours used up   -> SendTaskFailure(task_token, DropMarkerMissing)
  the wait raises -> SendTaskFailure(task_token, <error type>)
```

- **A synchronous invoke must finish within 15 minutes.** So the state invokes asynchronously and
  waits for the token. The three paths above return it. These failures return no token:
  - creating a client or the logger, or reading `LANDING_BUCKET` or `load_date`, all before the
    wait starts
  - either token step, such as a missing `task_token` or a failed `SendTaskSuccess` or
    `SendTaskFailure` call

  Each one leaves the state waiting until its `TimeoutSeconds`.
- **A durable function is invoked by a qualified ARN**, here the `live` alias. By its bare ARN, it
  is refused.
- **The handler runs from its first line each time it resumes.** Every log call and AWS call sits
  inside a step, so each one runs once.
- **The wait stops on the attempt number.** The SDK restores a checkpointed state only when it is
  truthy. So when the state held a counter, the counter could restart from zero.
- **The SDK is bundled into the deployment package.** It requires a newer boto3 than the runtime
  ships. `task build-wait-for-drop-marker-bundle` builds `infra/.build/wait_for_drop_marker`, and
  `terraform plan` zips it.

## The manifest fixes the run's file list

`ListDropFiles` writes every `.csv.gz` key per table to `s3://<bucket>/pipeline_manifests/<run_id>.json`.
The header check and every table's load read that file. When a file lands after the listing, this
run neither checks nor loads it. A file can never be loaded without its check.

Only the manifest's key moves through the state machines. Step Functions caps a state's payload at
256 KB. A drop's key list can pass that.

## The ECS load streams each file through Polars on one Fargate task per table

For each file of its table, `containers/load_gz_csv_table/load_gz_csv_table.py`:

1. downloads the `.csv.gz` to the task's disk
2. decompresses it beside it, because Polars streams a plain CSV and cannot stream gzip
3. scans it with `infer_schema=False`, so every column is a string named from the file's header
4. compares that header with the catalog's columns, and fails on any difference, including order
5. streams it into one zstd Parquet file with `sink_parquet`

It then deletes the table's `load_date` partition and uploads the new files. A rerun replaces the
partition whole.

- **Memory stays flat** however large a file is, because both the scan and the sink stream.
- **Disk bounds the load.** It holds one file's `.csv.gz` and `.csv` at a time, plus every Parquet
  file of the table. `load_task_disk_gib` sets it, up to Fargate's 200 GiB.
- **Every column loads as a string.** A cast would turn values like `N/A`, `(500)` or a leading
  zero into nulls. Typing belongs to whatever reads the table.
- **It replaces a Glue Spark load.** The task starts in about a minute, needs no cluster, and costs
  one task's CPU and memory. Gzip cannot be split, so a Spark load gets no faster than its largest
  file either. Past one task's disk, the Spark load is the one to use.

## `compute_scd2_load_stats` runs on its own

`glue_jobs/compute_scd2_load_stats.py` appends one row per load of an SCD2 table to the
`scd2_load_stats` table. It is not part of the state machines. `infra/glue_job_compute_scd2_load_stats.tf`
shows how to start it. It checks its result against the catalog before writing, as the other jobs
do.

## Deploying runs the tests, plans, applies, applies the tables, then pushes the image

1. Copy `infra/terraform.tfvars.example` to `infra/<environment>.tfvars` and fill it in.
2. Run the `Jenkinsfile`, or the same steps by hand: `task test`,
   `task build-wait-for-drop-marker-bundle`, the load image build, `terraform plan`,
   `terraform apply`, `apply_glue_tables.py`, and the image push.
3. Each address in `notification_emails` receives an SNS confirmation email. It receives nothing
   until it is confirmed.

The ECS task needs private subnets with a route to S3, Glue, ECR and CloudWatch Logs, through NAT or
VPC endpoints.

## Tests run without AWS

```bash
task setup
task test
task lint     # ruff, mypy, terraform fmt and validate
```

The tests cover the logger's record and its fail-open paths, the Polars load on a small gzipped
CSV and its refusal of a reordered header, and when the durable wait stops. Each file in
`schemas/` is read with its `DATABASE` and `BUCKET` placeholders filled. botocore's model of Glue
then checks the result as a `CreateTable` and an `UpdateTable` request. The Glue jobs import
`awsglue`. Only Glue provides it, so no test imports the jobs.

## What this leaves out

- **Catch states.** The EventBridge rule covers every ending.
- **Express workflows.** They emit no EventBridge events, so the failure rule could not see them.
- **Retrying a load.** A failed table fails the run. A rerun of the day replaces each partition
  whole.
- **Typed columns.** Every vendor column is a string.
- **Firehose or an event bus for log lines.** Each event costs one S3 PUT. That suits a run that
  logs tens of events at INFO, as the worked pipeline does. Firehose starts to pay once a run logs
  many thousands.
