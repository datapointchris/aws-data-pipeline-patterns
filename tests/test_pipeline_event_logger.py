import json

from pipeline_event_logger import PIPELINE_EVENTS_TABLE
from pipeline_event_logger import PipelineEventLogger


class RecordingS3:
    def __init__(self):
        self.objects = []

    def put_object(self, **request):
        self.objects.append(request)


class FailingS3:
    def put_object(self, **request):
        raise ConnectionError('S3 is unreachable')


def test_event_lands_in_its_run_partition_with_attributes_as_json(capsys):
    s3 = RecordingS3()
    pipeline_logger = PipelineEventLogger(s3, 'bucket', 'run-1', 'load-gz-csv-table')

    pipeline_logger.info('table loaded', table='orders', rows=1200)

    [request] = s3.objects
    event = json.loads(request['Body'])
    assert request['Bucket'] == 'bucket'
    assert request['Key'] == f'{PIPELINE_EVENTS_TABLE}/event_date={event["event_ts"][:10]}/run-1/{event["event_id"]}.json'
    assert event['component_name'] == 'load-gz-csv-table'
    assert event['level'] == 'INFO'
    assert json.loads(event['attributes']) == {'rows': 1200, 'table': 'orders'}
    assert capsys.readouterr().out.startswith('INFO run_id=run-1 table loaded {"rows": 1200, "table": "orders"}')


def test_exception_records_its_type_and_line_but_not_its_message():
    s3 = RecordingS3()
    pipeline_logger = PipelineEventLogger(s3, 'bucket', 'run-1', 'check-run')

    try:
        raise ValueError('customer 4411 has a bad row')
    except ValueError:
        pipeline_logger.exception('run check failed')

    event = json.loads(s3.objects[0]['Body'])
    assert event['level'] == 'ERROR'
    assert event['exception_type'] == 'ValueError'
    assert event['exception_location'].startswith('test_pipeline_event_logger.py:')
    assert 'customer 4411' not in s3.objects[0]['Body'].decode()


def test_logging_never_fails_the_job(capsys):
    pipeline_logger = PipelineEventLogger(FailingS3(), 'bucket', None, 'record-run-start')

    pipeline_logger.info('run started')

    assert pipeline_logger.run_id.startswith('standalone-')
    assert 'pipeline_events write failed, the job continues without it' in capsys.readouterr().out


def test_debug_below_the_level_writes_nothing(capsys):
    s3 = RecordingS3()
    pipeline_logger = PipelineEventLogger(s3, 'bucket', 'run-1', 'check-run', 'info')

    pipeline_logger.debug('null counts per column', null_counts={'id': 0})

    assert not pipeline_logger.debug_enabled
    assert s3.objects == []
    assert capsys.readouterr().out == ''
