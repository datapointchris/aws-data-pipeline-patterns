"""List every vendor file the run will load, and write the list to the run's manifest.

The manifest is the one list of files that the whole run agrees on. The header check reads it, and
each table's load reads its own table's keys from it. A file that lands after this step is
therefore neither checked nor loaded by this run, rather than loaded without a check.

The manifest is written to s3://<lake>/pipeline_manifests/<run_id>.json, and the state machine
passes its key along. The key list is never passed through the state machine itself, because a
state's input is capped at 256 KB.
"""

import json
import os

import boto3

from pipeline_event_logger import PipelineEventLogger

VENDOR_PREFIX = 'vendor/'
MANIFEST_PREFIX = 'pipeline_manifests/'


def list_table_files(s3, landing_bucket: str, table: str) -> list:
    keys: list[str] = []
    for page in s3.get_paginator('list_objects_v2').paginate(Bucket=landing_bucket, Prefix=f'{VENDOR_PREFIX}{table}/'):
        keys.extend(item['Key'] for item in page.get('Contents', []) if item['Key'].endswith('.csv.gz'))
    return sorted(keys)


def handler(event: dict, context: object) -> dict:
    """Write the run's manifest and return its key.

    Args:
        event: run_id, load_date, log_level and tables, from the ingest state machine.
        context: Unused Lambda context.

    Raises:
        ValueError: If any table has no files. A load of nothing that reports success looks exactly
            like a working run.
    """
    s3 = boto3.client('s3')
    pipeline_logger = PipelineEventLogger(
        s3, os.environ.get('PIPELINE_EVENTS_BUCKET'), event.get('run_id'), 'list-drop-files', event.get('log_level')
    )
    try:
        return write_manifest(s3, pipeline_logger, event)
    except Exception:
        pipeline_logger.exception('listing the drop failed')
        raise


def write_manifest(s3, pipeline_logger: PipelineEventLogger, event: dict) -> dict:
    landing_bucket = os.environ['LANDING_BUCKET']
    manifest = {
        'run_id': pipeline_logger.run_id,
        'load_date': event['load_date'],
        'landing_bucket': landing_bucket,
        'tables': {},
    }
    for table in event['tables']:
        keys = list_table_files(s3, landing_bucket, table)
        manifest['tables'][table] = keys
        pipeline_logger.info('listed table files', table=table, files=len(keys))
        pipeline_logger.debug('table file keys', table=table, keys=keys)

    tables_without_files = [table for table, keys in manifest['tables'].items() if not keys]
    if tables_without_files:
        raise ValueError(f'No .csv.gz files under {VENDOR_PREFIX}<table>/ for: {", ".join(tables_without_files)}')

    manifest_key = f'{MANIFEST_PREFIX}{pipeline_logger.run_id}.json'
    s3.put_object(Bucket=os.environ['LAKE_BUCKET'], Key=manifest_key, Body=json.dumps(manifest, indent=2).encode('utf-8'))
    pipeline_logger.info('manifest written', manifest_key=manifest_key)
    return {'manifest_key': manifest_key}
