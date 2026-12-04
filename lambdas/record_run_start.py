"""The main state machine's first step: settle the run's parameters and record that the run started.

The state machine stores what this returns and hands it to every later step. So run_id, load_date,
log_level and the table list are decided once, here, and nothing downstream decides them again.
"""

import datetime as dt
import os

import boto3

from pipeline_event_logger import PipelineEventLogger


def handler(event: dict, context: object) -> dict:
    """Return the run's parameters.

    Args:
        event: run_id, which is the main execution's name, merged with the execution's own input.
            load_date and log_level are optional, so a rerun can target an earlier date or turn on
            DEBUG for one run.
        context: Unused Lambda context.
    """
    s3 = boto3.client('s3')
    pipeline_logger = PipelineEventLogger(
        s3, os.environ.get('PIPELINE_EVENTS_BUCKET'), event.get('run_id'), 'record-run-start', event.get('log_level')
    )
    try:
        return record_run_start(pipeline_logger, event)
    except Exception:
        pipeline_logger.exception('recording the run start failed')
        raise


def record_run_start(pipeline_logger: PipelineEventLogger, event: dict) -> dict:
    run_parameters = {
        'run_id': pipeline_logger.run_id,
        'load_date': event.get('load_date') or dt.datetime.now(dt.UTC).date().isoformat(),
        'log_level': (event.get('log_level') or 'INFO').upper(),
        'tables': os.environ['VENDOR_TABLES'].split(','),
    }
    pipeline_logger.info('run started', **run_parameters)
    return run_parameters
