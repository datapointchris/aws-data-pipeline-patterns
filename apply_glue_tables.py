# /// script
# requires-python = ">=3.11"
# dependencies = ["boto3", "pyyaml"]
# ///
"""Make each Glue table match its file in schemas/, creating it when it does not exist.

uv run apply_glue_tables.py --database <glue database> --bucket <bucket> [--dry-run]
"""

import argparse
import difflib
import pathlib
import string
import sys

import boto3
import yaml

# The names a table file fills in come from the shared/ modules that own them.
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent / 'shared'))
from glue_table_location import SNAPSHOTS_TABLE_SUFFIX
from pipeline_event_logger import PIPELINE_EVENTS_TABLE


def read_table_request(path: pathlib.Path, database: str, bucket: str) -> dict:
    """Fill the placeholders a table file names, and leave ${event_date} and ${load_date} for Athena.

    ${SNAPSHOTS_TABLE} is the file's stem, such as orders_snapshots, and ${TABLE} is that stem
    without its _snapshots suffix, such as orders. A vendor table's name is then its file's name alone.
    """
    text = string.Template(path.read_text()).safe_substitute(
        DATABASE=database,
        BUCKET=bucket,
        PIPELINE_EVENTS_TABLE=PIPELINE_EVENTS_TABLE,
        SNAPSHOTS_TABLE=path.stem,
        TABLE=path.stem.removesuffix(SNAPSHOTS_TABLE_SUFFIX),
    )
    return yaml.safe_load(text)


def table_input_in_glue(glue, database: str, name: str) -> dict | None:
    """The table as a TableInput, without the fields only Glue writes, such as CreateTime. None when it does not exist."""
    try:
        table = glue.get_table(DatabaseName=database, Name=name)['Table']
    except glue.exceptions.EntityNotFoundException:
        return None
    table_input_fields = glue.meta.service_model.shape_for('TableInput').members
    return {field: value for field, value in table.items() if field in table_input_fields}


def print_table_diff(table_in_glue: dict, table_in_file: dict, name: str, path: pathlib.Path) -> None:
    diff_lines = difflib.unified_diff(
        yaml.safe_dump(table_in_glue, width=200).splitlines(keepends=True),
        yaml.safe_dump(table_in_file, width=200).splitlines(keepends=True),
        fromfile=f'{name} in Glue',
        tofile=str(path),
    )
    sys.stdout.writelines(diff_lines)


def apply_table(glue, path: pathlib.Path, database: str, bucket: str, dry_run: bool) -> None:
    table_request = read_table_request(path, database, bucket)
    table_in_file = table_request['TableInput']
    name = table_in_file['Name']
    table_in_glue = table_input_in_glue(glue, table_request['DatabaseName'], name)

    if table_in_glue is None:
        print(f'{name}: create')
        if not dry_run:
            glue.create_table(**table_request)
        return

    if table_in_glue == table_in_file:
        print(f'{name}: no changes')
        return

    print_table_diff(table_in_glue, table_in_file, name, path)
    if not dry_run:
        glue.update_table(**table_request)
        print(f'{name}: updated')


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--database', required=True, help='The Glue database, such as vendor_pipeline_dev.')
    parser.add_argument('--bucket', required=True, help='The bucket the tables read, such as example-dev.')
    parser.add_argument('--schemas', type=pathlib.Path, default=pathlib.Path('schemas'), help='The directory of table files.')
    parser.add_argument('--dry-run', action='store_true', help='Print what would change, and change nothing.')
    arguments = parser.parse_args()

    glue = boto3.client('glue')
    for path in sorted(arguments.schemas.glob('*.yaml')):
        apply_table(glue, path, arguments.database, arguments.bucket, arguments.dry_run)


if __name__ == '__main__':
    main()
