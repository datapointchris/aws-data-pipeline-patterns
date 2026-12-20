"""The main state machine's check once every table has loaded, and the step that publishes the run.

Each table's own load already checked its partition in <table>_snapshots. This step is the run-level
gate. It catches a table that never ran, such as one missing from the fan-out, which no per-table
check can see. Once every table passes, it points each current table, such as customers, at the
run's load_date folder. A run that fails anywhere moves no current table.
"""

import os

import boto3

from glue_table_location import load_partition_location
from glue_table_location import point_current_table_at_load
from glue_table_location import snapshots_table_name
from pipeline_event_logger import PipelineEventLogger


def partition_parquet_objects(s3, glue, database: str, table: str, load_date: str) -> list:
    snapshots = glue.get_table(DatabaseName=database, Name=snapshots_table_name(table))['Table']
    bucket, _, partition_prefix = load_partition_location(snapshots, load_date)[len('s3://') :].partition('/')
    objects: list[dict] = []
    for page in s3.get_paginator('list_objects_v2').paginate(Bucket=bucket, Prefix=partition_prefix):
        objects.extend(item for item in page.get('Contents', []) if item['Key'].endswith('.parquet'))
    return objects


def handler(event: dict, context: object) -> dict:
    """Fail unless every table in the run has Parquet in its load_date partition, then point each current table there.

    Args:
        event: run_id, load_date, log_level and tables, from the main state machine.
        context: Unused Lambda context.
    """
    s3 = boto3.client('s3')
    glue = boto3.client('glue')
    pipeline_logger = PipelineEventLogger(
        s3, os.environ.get('PIPELINE_EVENTS_BUCKET'), event.get('run_id'), 'check-run', event.get('log_level')
    )
    try:
        return check_run(s3, glue, pipeline_logger, event)
    except Exception:
        pipeline_logger.exception('run check failed')
        raise


def check_run(s3, glue, pipeline_logger: PipelineEventLogger, event: dict) -> dict:
    database = os.environ['GLUE_DATABASE']
    tables_without_parquet = []
    for table in event['tables']:
        objects = partition_parquet_objects(s3, glue, database, table, event['load_date'])
        pipeline_logger.info('table partition checked', table=table, files=len(objects), bytes=sum(item['Size'] for item in objects))
        if not objects:
            tables_without_parquet.append(table)

    if tables_without_parquet:
        raise ValueError(f'No Parquet in load_date={event["load_date"]} for: {", ".join(tables_without_parquet)}')

    for table in event['tables']:
        point_current_table_at_load(glue, database, table, event['load_date'])
        pipeline_logger.info('current table pointed at the load', table=table, load_date=event['load_date'])
    return {'tables_checked': len(event['tables'])}
