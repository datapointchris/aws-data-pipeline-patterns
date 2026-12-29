"""Email the run's result through the SNS topic, from either of the two places that learn how a run ended.

- The main state machine's last state invokes it after a run succeeds, with run_id, execution_arn
  and started_ts.
- The EventBridge rule in infra/eventbridge_main_run_failed.tf invokes it when the main execution
  ends FAILED, TIMED_OUT or ABORTED. No Catch inside the state machine can see all three, because
  a timeout or an abort ends the execution before any Catch runs.

Either way it records the outcome as an event, reads the run's events back from S3, and publishes
one summary. The summary lists every warning and error, and the Athena query that returns the rest.
"""

import collections
import datetime as dt
import json
import os

import boto3

from pipeline_event_logger import PIPELINE_EVENTS_TABLE
from pipeline_event_logger import PipelineEventLogger
from pipeline_event_logger import run_events_prefix

MAX_PROBLEMS_IN_EMAIL = 50


def run_outcome(event: dict) -> dict:
    """Read the run's id, status and start date from either caller's event."""
    if event.get('source') == 'aws.states':
        detail = event['detail']
        return {
            'run_id': detail['name'],
            'status': detail['status'],
            'error': detail.get('error'),
            'execution_arn': detail['executionArn'],
            'started_date': dt.datetime.fromtimestamp(detail['startDate'] / 1000, dt.UTC).date(),
            'log_level': None,
        }
    return {
        'run_id': event['run_id'],
        'status': 'SUCCEEDED',
        'error': None,
        'execution_arn': event['execution_arn'],
        'started_date': dt.date.fromisoformat(event['started_ts'][:10]),
        'log_level': event.get('log_level'),
    }


def read_run_events(s3, bucket: str, run_id: str, started_date: dt.date) -> list:
    """Read every event of one run, from each event_date between its start and today."""
    events = []
    event_date = started_date
    today = dt.datetime.now(dt.UTC).date()
    while event_date <= today:
        for page in s3.get_paginator('list_objects_v2').paginate(Bucket=bucket, Prefix=run_events_prefix(event_date, run_id)):
            for item in page.get('Contents', []):
                events.append(json.loads(s3.get_object(Bucket=bucket, Key=item['Key'])['Body'].read()))
        event_date += dt.timedelta(days=1)
    return sorted(events, key=lambda event: event['event_ts'])


def summarize_run(outcome: dict, events: list, region: str, database: str) -> str:
    lines = [f'Run {outcome["run_id"]} {outcome["status"]}.']
    if outcome['error']:
        lines.append(f'Error: {outcome["error"]}')
    lines.append(f'{len(events)} events recorded.')
    lines.append('')

    problems = [event for event in events if event['level'] in ('WARNING', 'ERROR')]
    if problems:
        lines.append('Warnings and errors:')
        for event in problems[:MAX_PROBLEMS_IN_EMAIL]:
            attributes = f' {event["attributes"]}' if event.get('attributes') else ''
            exception = f' [{event["exception_type"]} at {event["exception_location"]}]' if event.get('exception_type') else ''
            lines.append(f'  {event["event_ts"]} {event["level"]:<7} {event["component_name"]}: {event["message"]}{attributes}{exception}')
        if len(problems) > MAX_PROBLEMS_IN_EMAIL:
            lines.append(f'  and {len(problems) - MAX_PROBLEMS_IN_EMAIL} more')
        lines.append('')

    lines.append('Events by component:')
    component_counts = collections.Counter(event['component_name'] for event in events)
    lines.extend(f'  {component:<28} {count}' for component, count in sorted(component_counts.items()))
    lines.append('')

    lines.append('Every event of the run, in Athena:')
    lines.append(
        f'  SELECT * FROM {database}.{PIPELINE_EVENTS_TABLE}'
        f" WHERE event_date >= '{outcome['started_date'].isoformat()}' AND run_id = '{outcome['run_id']}'"
        f' ORDER BY event_ts'
    )
    lines.append('The execution, in the Step Functions console:')
    lines.append(f'  https://{region}.console.aws.amazon.com/states/home?region={region}#/v2/executions/details/{outcome["execution_arn"]}')
    return '\n'.join(lines)


def handler(event: dict, context: object) -> None:
    """Record the run's outcome and email its summary.

    Args:
        event: The main state machine's success payload, or an EventBridge
            "Step Functions Execution Status Change" event.
        context: Unused Lambda context.
    """
    s3 = boto3.client('s3')
    sns = boto3.client('sns')
    outcome = run_outcome(event)
    pipeline_logger = PipelineEventLogger(
        s3, os.environ.get('PIPELINE_EVENTS_BUCKET'), outcome['run_id'], 'notify-run-result', outcome['log_level']
    )
    try:
        notify_run_result(s3, sns, pipeline_logger, outcome)
    except Exception:
        pipeline_logger.exception('notifying the run result failed')
        raise


def notify_run_result(s3, sns, pipeline_logger: PipelineEventLogger, outcome: dict) -> None:
    # One message for every outcome, so a query on it finds every run. status and the level say
    # which outcome it was.
    log_run_end = pipeline_logger.info if outcome['status'] == 'SUCCEEDED' else pipeline_logger.error
    log_run_end('run ended', status=outcome['status'], error=outcome['error'])

    events = read_run_events(s3, os.environ['PIPELINE_EVENTS_BUCKET'], outcome['run_id'], outcome['started_date'])
    sns.publish(
        TopicArn=os.environ['RUN_RESULT_TOPIC_ARN'],
        Subject=f'[{outcome["status"]}] pipeline run {outcome["run_id"]}'[:100],
        Message=summarize_run(outcome, events, os.environ['AWS_REGION'], os.environ['GLUE_DATABASE']),
    )
    pipeline_logger.info('run result emailed', events=len(events))
