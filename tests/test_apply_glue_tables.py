import pathlib
import re

import boto3
import pytest
from botocore.stub import Stubber

from apply_glue_tables import read_table_request

SCHEMAS = pathlib.Path(__file__).parent.parent / 'schemas'


@pytest.mark.parametrize('path', sorted(SCHEMAS.glob('*.yaml')), ids=lambda path: path.stem)
def test_schema_file_is_a_glue_request_with_every_placeholder_filled(path):
    request = read_table_request(path, 'vendor_pipeline_dev', 'example-dev')
    # Athena fills the partition placeholders at query time, so only they stay.
    assert set(re.findall(r'\$\{(\w+)\}', str(request))) <= {'event_date', 'load_date'}

    glue = boto3.client('glue', region_name='us-east-1', aws_access_key_id='test', aws_secret_access_key='test')
    with Stubber(glue) as stub:
        stub.add_response('create_table', {}, request)
        glue.create_table(**request)
        stub.add_response('update_table', {}, request)
        glue.update_table(**request)
