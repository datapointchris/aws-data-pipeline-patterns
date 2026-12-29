"""A durable Lambda that waits for the vendor's drop marker, then hands the ingest state machine its task token back.

The vendor writes s3://<landing>/drop_complete/<load_date> once every file of a drop is in place.
This function checks for that object every POLL_MINUTES. Between checks the execution is suspended
and nothing is billed.

Step Functions cannot wait on it with a plain synchronous invoke. A synchronous invoke must finish
within 15 minutes, and this wait can run for hours. So the ingest state machine invokes the live
alias with InvocationType Event and a task token. The function returns that token, with
SendTaskSuccess or SendTaskFailure, when the marker is found, when the hours run out, and when the
wait raises. A failure before the wait starts, such as a missing LANDING_BUCKET or load_date, or in
either token step returns no token. The state machine then waits until its TimeoutSeconds.

A durable handler runs again from its first line each time the execution resumes. Every log call
and every AWS call therefore sits inside a step, so each runs once rather than once per resume.
Creating the clients and the logger is not an effect, so it stays at the top of the handler.
"""

import json
import os

import boto3
from aws_durable_execution_sdk_python import DurableContext
from aws_durable_execution_sdk_python import durable_execution
from aws_durable_execution_sdk_python.config import Duration
from aws_durable_execution_sdk_python.waits import WaitForConditionConfig
from aws_durable_execution_sdk_python.waits import WaitForConditionDecision

from pipeline_event_logger import PipelineEventLogger

POLL_MINUTES = 10
DROP_MARKER_PREFIX = 'drop_complete/'


def drop_marker_exists(s3, landing_bucket: str, marker_key: str) -> bool:
    return s3.list_objects_v2(Bucket=landing_bucket, Prefix=marker_key, MaxKeys=1).get('KeyCount', 0) > 0


def next_check(state: dict, attempt: int) -> WaitForConditionDecision:
    """Stop once the marker is found or the wait has used its hours, otherwise check again later.

    The stop is computed from attempt rather than a counter kept in state. The SDK restores
    checkpointed state only when it is truthy, so a counter can silently restart from zero.
    Attempts count from 1, so attempt n comes after n - 1 waits, and the last check falls at the
    full DROP_WAIT_HOURS.
    """
    max_waits = int(os.environ['DROP_WAIT_HOURS']) * 60 // POLL_MINUTES
    if state['marker_found'] or attempt > max_waits:
        return WaitForConditionDecision.stop_polling()
    return WaitForConditionDecision.continue_waiting(Duration.from_minutes(POLL_MINUTES))


def return_task_token(stepfunctions, pipeline_logger: PipelineEventLogger, task_token: str, marker_key: str, marker_found: bool) -> None:
    # One message for both outcomes, so a query on it finds every wait. marker_found and the
    # level say which outcome it was.
    log_wait_end = pipeline_logger.info if marker_found else pipeline_logger.error
    log_wait_end('drop marker wait ended', marker_key=marker_key, marker_found=marker_found, waited_hours=os.environ['DROP_WAIT_HOURS'])
    if marker_found:
        stepfunctions.send_task_success(taskToken=task_token, output=json.dumps({'drop_marker_key': marker_key}))
        return
    stepfunctions.send_task_failure(
        taskToken=task_token,
        error='DropMarkerMissing',
        cause=f'No {marker_key} in the landing bucket after {os.environ["DROP_WAIT_HOURS"]} hours.',
    )


def fail_task_token(stepfunctions, pipeline_logger: PipelineEventLogger, task_token: str, error_type: str, cause: str) -> None:
    pipeline_logger.error('waiting for the drop marker failed', error_type=error_type)
    stepfunctions.send_task_failure(taskToken=task_token, error=error_type, cause=cause)


@durable_execution
def handler(event: dict, context: DurableContext) -> dict:
    """Wait for the drop marker of event['load_date'], then return event['task_token'].

    Args:
        event: task_token, run_id, load_date and log_level, from the ingest state machine.
        context: The durable context, which runs the steps and the waits.
    """
    s3 = boto3.client('s3')
    stepfunctions = boto3.client('stepfunctions')
    pipeline_logger = PipelineEventLogger(
        s3, os.environ.get('PIPELINE_EVENTS_BUCKET'), event.get('run_id'), 'wait-for-drop-marker', event.get('log_level')
    )
    landing_bucket = os.environ['LANDING_BUCKET']
    marker_key = f'{DROP_MARKER_PREFIX}{event["load_date"]}'

    def check_for_drop_marker(state: dict, check_context: object) -> dict:
        marker_found = drop_marker_exists(s3, landing_bucket, marker_key)
        pipeline_logger.debug('checked for the drop marker', marker_key=marker_key, marker_found=marker_found)
        return {'marker_found': marker_found}

    try:
        final_state = context.wait_for_condition(
            check=check_for_drop_marker,
            config=WaitForConditionConfig(wait_strategy=next_check, initial_state={'marker_found': False}),
            name='wait-for-drop-marker',
        )
    except Exception as error:
        # Python unbinds error when the except block ends, so the step gets plain strings.
        error_type = type(error).__name__
        cause = str(error)[:256]
        context.step(
            lambda step_context: fail_task_token(stepfunctions, pipeline_logger, event['task_token'], error_type, cause),
            name='fail-task-token',
        )
        raise

    context.step(
        lambda step_context: return_task_token(
            stepfunctions, pipeline_logger, event['task_token'], marker_key, final_state['marker_found']
        ),
        name='return-task-token',
    )
    return final_state
