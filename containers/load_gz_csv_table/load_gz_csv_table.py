"""Load one table's gzipped CSV files into a dated Parquet partition with Polars, as one ECS Fargate task.

It does the job of a Glue Spark load without a cluster. For each file in the run's manifest:

1. Download the .csv.gz to the task's local disk.
2. Decompress it to a .csv beside it. Polars streams a plain CSV, and it cannot stream gzip.
3. Scan it with every column as a string, and check the header against the Glue Catalog.
4. Stream it into one Parquet file, so memory stays flat however large the file is.

Then it replaces the table's load_date partition in S3 with those Parquet files. The tables use
partition projection, so no partition is registered anywhere.

Every column loads as a string. A cast would turn values like N/A, (500) or a leading zero into
nulls, so typing belongs to whatever reads the table.

The run's values arrive as environment variables. The per-table state machine passes RUN_ID,
LOG_LEVEL, TABLE, LOAD_DATE and MANIFEST_KEY as container overrides. The task definition sets the
rest.
"""

import gzip
import json
import os
import pathlib
import shutil
import tempfile

import boto3
import polars as pl

from csv_header_catalog_comparison import header_problem
from glue_table_location import load_partition_location
from glue_table_location import snapshots_table_name
from pipeline_event_logger import PipelineEventLogger

DECOMPRESS_CHUNK_BYTES = 16 * 1024 * 1024


def catalog_table(glue, database: str, table: str, load_date: str) -> dict:
    """Read the snapshots table's load_date folder and data columns, and check it is partitioned by load_date."""
    snapshots_table = snapshots_table_name(table)
    definition = glue.get_table(DatabaseName=database, Name=snapshots_table)['Table']
    partition_keys = [key['Name'] for key in definition.get('PartitionKeys', [])]
    if partition_keys != ['load_date']:
        raise ValueError(f'{database}.{snapshots_table} is partitioned by {partition_keys}, and this job writes load_date partitions')
    return {
        'partition_location': load_partition_location(definition, load_date),
        'columns': [column['Name'] for column in definition['StorageDescriptor']['Columns']],
    }


def decompress(gzip_path: pathlib.Path, csv_path: pathlib.Path) -> None:
    with gzip.open(gzip_path, 'rb') as compressed, csv_path.open('wb') as decompressed:
        shutil.copyfileobj(compressed, decompressed, DECOMPRESS_CHUNK_BYTES)


def convert_csv_to_parquet(csv_path: pathlib.Path, parquet_path: pathlib.Path, expected_columns: list) -> None:
    """Stream one CSV into one Parquet file, after checking its header against the catalog.

    infer_schema=False reads every column as a string, named from the file's own header. Polars
    would otherwise take the names from a schema argument by position. A reordered file would then
    load with every column mislabeled, and nothing would fail.
    """
    csv_scan = pl.scan_csv(csv_path, infer_schema=False)
    problem = header_problem(expected_columns, csv_scan.collect_schema().names())
    if problem is not None:
        raise ValueError(f'the header of {csv_path.name} does not match the catalog: {problem}')
    csv_scan.sink_parquet(parquet_path, compression='zstd')


def replace_partition(s3, bucket: str, partition_prefix: str, parquet_paths: list) -> None:
    """Delete the partition's existing objects, then upload the new files.

    A failure partway leaves the partition incomplete and the run red. A rerun replaces it whole.
    """
    stale_objects: list[dict] = []
    for page in s3.get_paginator('list_objects_v2').paginate(Bucket=bucket, Prefix=partition_prefix):
        stale_objects.extend({'Key': item['Key']} for item in page.get('Contents', []))
    for start in range(0, len(stale_objects), 1000):
        s3.delete_objects(Bucket=bucket, Delete={'Objects': stale_objects[start : start + 1000]})
    for parquet_path in parquet_paths:
        s3.upload_file(str(parquet_path), bucket, f'{partition_prefix}{parquet_path.name}')


def main() -> None:
    s3 = boto3.client('s3')
    glue = boto3.client('glue')
    pipeline_logger = PipelineEventLogger(
        s3, os.environ.get('PIPELINE_EVENTS_BUCKET'), os.environ.get('RUN_ID'), 'load-gz-csv-table', os.environ.get('LOG_LEVEL')
    )
    try:
        load_table(s3, glue, pipeline_logger)
    except Exception:
        pipeline_logger.exception('load failed', table=os.environ.get('TABLE'))
        raise


def load_table(s3, glue, pipeline_logger: PipelineEventLogger) -> None:
    table = os.environ['TABLE']
    load_date = os.environ['LOAD_DATE']
    manifest = json.loads(s3.get_object(Bucket=os.environ['BUCKET'], Key=os.environ['MANIFEST_KEY'])['Body'].read())
    keys = manifest['tables'][table]
    definition = catalog_table(glue, os.environ['GLUE_DATABASE'], table, load_date)
    pipeline_logger.info('load started', table=table, load_date=load_date, files=len(keys))

    work_dir = pathlib.Path(tempfile.mkdtemp())
    parquet_paths = []
    for key in keys:
        name = pathlib.Path(key).name.removesuffix('.csv.gz')
        gzip_path = work_dir / f'{name}.csv.gz'
        csv_path = work_dir / f'{name}.csv'
        parquet_path = work_dir / f'{name}.parquet'

        s3.download_file(manifest['landing_bucket'], key, str(gzip_path))
        decompress(gzip_path, csv_path)
        gzip_path.unlink()
        convert_csv_to_parquet(csv_path, parquet_path, definition['columns'])
        csv_path.unlink()
        parquet_paths.append(parquet_path)
        pipeline_logger.debug('file converted', table=table, key=key, parquet_bytes=parquet_path.stat().st_size)

    rows = pl.scan_parquet(parquet_paths).select(pl.len()).collect().item()
    bucket, _, partition_prefix = definition['partition_location'][len('s3://') :].partition('/')
    replace_partition(s3, bucket, partition_prefix, parquet_paths)
    pipeline_logger.info('table loaded', table=table, load_date=load_date, files=len(parquet_paths), rows=rows)

    if pipeline_logger.debug_enabled:
        null_counts = pl.scan_parquet(parquet_paths).null_count().collect().row(0, named=True)
        pipeline_logger.debug('null counts per column', table=table, null_counts=null_counts)

    shutil.rmtree(work_dir)


if __name__ == '__main__':
    main()
