"""A Glue Python shell job: check the header of every file in the run's manifest against its table in the Glue Catalog.

Only the first HEADER_BYTES of each object are fetched. Gzip is a stream, so its leading block
inflates without the rest of the file, and a 6 GB object costs the same as a 6 MB one.

Every file is checked, not one per table, because a vendor can change the header partway through
a drop. Every mismatch is logged before the job fails, so one run reports every bad file.

The catalog is the contract here. apply_glue_tables.py writes each table's columns from schemas/,
and this job reads them.
A file whose header differs fails the run, and the table is never changed to match the file.

Written for Python 3.9, because Glue Python shell jobs run 3.9.
"""

import csv
import json
import sys
import zlib
from typing import Optional

import boto3
from awsglue.utils import getResolvedOptions

from glue_table_location import snapshots_table_name
from pipeline_event_logger import PipelineEventLogger

HEADER_BYTES = 64 * 1024

GZIP_WINDOW_BITS = 47
"""zlib reads a gzip wrapper, rather than a bare DEFLATE stream, when 32 is added to the window
size. 15 is the largest window, and 15 + 32 is the documented idiom."""


def catalog_columns(glue, database: str, table: str) -> list:
    response = glue.get_table(DatabaseName=database, Name=table)
    return [column['Name'] for column in response['Table']['StorageDescriptor']['Columns']]


def read_header(s3, bucket: str, key: str) -> list:
    """Read one gzipped CSV's header without downloading the file."""
    head = s3.get_object(Bucket=bucket, Key=key, Range=f'bytes=0-{HEADER_BYTES - 1}')['Body'].read()
    inflated = zlib.decompressobj(wbits=GZIP_WINDOW_BITS).decompress(head)
    newline = inflated.find(b'\n')
    if newline == -1:
        raise ValueError(f'{key} has no newline in its first {HEADER_BYTES} bytes once inflated. Raise HEADER_BYTES.')
    line = inflated[:newline].rstrip(b'\r').decode('utf-8').lstrip('﻿')
    return [name.strip() for name in next(csv.reader([line]))]


def header_problem(expected: list, actual: list) -> Optional[str]:
    """Describe how a file's header differs from the catalog, or return None when they match."""
    if actual == expected:
        return None
    missing = [column for column in expected if column not in actual]
    extra = [column for column in actual if column not in expected]
    if missing or extra:
        return f'missing {missing}, extra {extra}'
    return f'the same columns in another order: {actual}'


def main() -> None:
    optional_arguments = [name for name in ('run_id', 'log_level') if f'--{name}' in sys.argv]
    arguments = getResolvedOptions(sys.argv, ['manifest_key', 'bucket', 'glue_database', 'pipeline_events_bucket', *optional_arguments])

    s3 = boto3.client('s3')
    glue = boto3.client('glue')
    pipeline_logger = PipelineEventLogger(
        s3, arguments['pipeline_events_bucket'], arguments.get('run_id'), 'check-drop-headers', arguments.get('log_level')
    )
    try:
        check_drop_headers(s3, glue, pipeline_logger, arguments)
    except Exception:
        pipeline_logger.exception('header check failed')
        raise


def check_drop_headers(s3, glue, pipeline_logger: PipelineEventLogger, arguments: dict) -> None:
    manifest = json.loads(s3.get_object(Bucket=arguments['bucket'], Key=arguments['manifest_key'])['Body'].read())

    bad_files = 0
    for table, keys in manifest['tables'].items():
        expected = catalog_columns(glue, arguments['glue_database'], snapshots_table_name(table))
        for key in keys:
            problem = header_problem(expected, read_header(s3, manifest['landing_bucket'], key))
            if problem is not None:
                bad_files += 1
                pipeline_logger.error('header does not match the catalog', table=table, key=key, problem=problem)
        pipeline_logger.info('table headers checked', table=table, files=len(keys))

    if bad_files:
        raise ValueError(f'{bad_files} files have a header that does not match the Glue Catalog. Each is logged with its table and key.')


if __name__ == '__main__':
    main()
