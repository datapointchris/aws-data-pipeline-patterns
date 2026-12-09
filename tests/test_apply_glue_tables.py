import copy
import datetime as dt
import pathlib

import boto3
import pytest
from botocore.stub import Stubber

from apply_glue_tables import fields_the_file_sets
from apply_glue_tables import read_table_request

SCHEMAS = pathlib.Path(__file__).parent.parent / 'schemas'


def read_example_request(path):
    return read_table_request(path, 'vendor_pipeline_dev', 'example-dev')


@pytest.mark.parametrize('path', sorted(SCHEMAS.glob('*.yaml')), ids=lambda path: path.stem)
def test_schema_file_is_a_glue_request_with_every_placeholder_filled(path):
    request = read_example_request(path)
    assert 'DATABASE' not in str(request)
    assert 'BUCKET' not in str(request)

    glue = boto3.client('glue', region_name='us-east-1', aws_access_key_id='test', aws_secret_access_key='test')
    with Stubber(glue) as stub:
        stub.add_response('create_table', {}, request)
        glue.create_table(**request)
        stub.add_response('update_table', {}, request)
        glue.update_table(**request)


def test_only_what_the_file_sets_counts_as_a_difference():
    table_in_file = read_example_request(SCHEMAS / 'pipeline_events.yaml')['TableInput']
    table_in_glue = copy.deepcopy(table_in_file)
    table_in_glue.update(DatabaseName='vendor_pipeline_dev', CreateTime=dt.datetime(2026, 12, 1), VersionId='3')
    table_in_glue['StorageDescriptor'].update(Compressed=False, NumberOfBuckets=-1, Parameters={})
    assert fields_the_file_sets(table_in_glue, table_in_file) == table_in_file

    table_in_glue['Parameters']['set.outside.the.file'] = 'x'
    assert fields_the_file_sets(table_in_glue, table_in_file) != table_in_file
