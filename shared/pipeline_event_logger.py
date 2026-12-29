"""Log a pipeline's events to stdout and to the pipeline_events table, from a Lambda, a Glue job or a container.

Each call writes one line to stdout, which is how it reaches CloudWatch. When a bucket is given, it
also writes one JSON object to

    s3://<bucket>/pipeline_events/event_date=<YYYY-MM-DD>/<run_id>/<event_id>.json

The pipeline_events table in schemas/pipeline_events.yaml reads those objects. One Athena
query then returns every event of a run, whichever service wrote it.

Logging never fails the job that calls it:
- With no run_id, the logger makes one, standalone-<uuid>, for a job started on its own.
- With no bucket, it writes stdout only.
- When the S3 write fails, it prints a warning to stdout and the job carries on.

Written for Python 3.9, because Glue Python shell jobs run 3.9.
"""

import datetime as dt
import json
import logging
import pathlib
import sys
import traceback
import uuid
from typing import Any
from typing import Optional

PIPELINE_EVENTS_SCHEMA_VERSION = 1
"""Raised when a column of the pipeline_events table is renamed or changes type. Adding a column
leaves it alone, because older objects read the new column as null."""

PIPELINE_EVENTS_TABLE = 'pipeline_events'
"""The table's Glue name, and the key prefix its objects sit under. apply_glue_tables.py fills it
into schemas/pipeline_events.yaml, and the run-result email names the table by it."""


def run_events_prefix(event_date: dt.date, run_id: str) -> str:
    """The key prefix holding one run's events of one day, which the logger writes and a reader lists."""
    return f'{PIPELINE_EVENTS_TABLE}/event_date={event_date.isoformat()}/{run_id}/'


class PipelineEventLogger:
    """Write each event to stdout, and to the pipeline_events table when a bucket is given.

    Used like the standard logger, with keyword arguments as the event's attributes:

        pipeline_logger.info('loaded table', table='orders', rows=1200)

    The keyword arguments land in the table as one JSON string in the attributes column, so any
    event can carry whatever it needs without a schema change.
    """

    def __init__(self, s3: Any, bucket: Optional[str], run_id: Optional[str], component_name: str, level: Optional[str] = None) -> None:
        self.s3 = s3
        self.bucket = bucket or None
        self.run_id = run_id or f'standalone-{uuid.uuid4()}'
        self.component_name = component_name

        stdout_handler = logging.StreamHandler(sys.stdout)
        stdout_handler.setFormatter(logging.Formatter(f'%(levelname)s run_id={self.run_id} %(message)s'))
        self.logger = logging.getLogger('pipeline')
        self.logger.handlers = [stdout_handler]
        self.logger.setLevel((level or 'INFO').upper())
        self.logger.propagate = False
        self.debug_enabled = self.logger.isEnabledFor(logging.DEBUG)

    def debug(self, message: str, **attributes: Any) -> None:
        self.write_event(logging.DEBUG, message, attributes)

    def info(self, message: str, **attributes: Any) -> None:
        self.write_event(logging.INFO, message, attributes)

    def warning(self, message: str, **attributes: Any) -> None:
        self.write_event(logging.WARNING, message, attributes)

    def error(self, message: str, **attributes: Any) -> None:
        self.write_event(logging.ERROR, message, attributes)

    def exception(self, message: str, **attributes: Any) -> None:
        """Log an error with the exception being handled, from inside an except block.

        stdout gets the full traceback. The table gets only the exception's type and the line
        that raised it, because a traceback in a column makes the table hard to read and query.
        """
        self.write_event(logging.ERROR, message, attributes, exception=sys.exc_info()[1])

    def write_event(self, level: int, message: str, attributes: dict, exception: Optional[BaseException] = None) -> None:
        if not self.logger.isEnabledFor(level):
            return

        attributes_json = json.dumps(attributes, default=str, sort_keys=True) if attributes else None
        self.logger.log(level, f'{message} {attributes_json}' if attributes_json else message, exc_info=exception)

        if self.bucket is None:
            return

        event_ts = dt.datetime.now(dt.timezone.utc)
        event = {
            'event_id': str(uuid.uuid4()),
            'event_ts': event_ts.strftime('%Y-%m-%d %H:%M:%S.%f')[:-3],
            'schema_version': PIPELINE_EVENTS_SCHEMA_VERSION,
            'run_id': self.run_id,
            'component_name': self.component_name,
            'level': logging.getLevelName(level),
            'message': message,
            'attributes': attributes_json,
            'exception_type': type(exception).__name__ if exception is not None else None,
            'exception_location': exception_location(exception) if exception is not None else None,
        }
        key = f'{run_events_prefix(event_ts.date(), self.run_id)}{event["event_id"]}.json'
        try:
            self.s3.put_object(Bucket=self.bucket, Key=key, Body=json.dumps(event).encode('utf-8'), ContentType='application/json')
        except Exception:
            self.logger.warning('pipeline_events write failed, the job continues without it', exc_info=True)


def exception_location(exception: BaseException) -> Optional[str]:
    """Name the line that raised, as `load_table.py:88 in write_partition`."""
    frames = traceback.extract_tb(exception.__traceback__)
    if not frames:
        return None
    frame = frames[-1]
    return f'{pathlib.Path(frame.filename).name}:{frame.lineno} in {frame.name}'
