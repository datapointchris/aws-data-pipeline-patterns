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
from typing import Any

import boto3
import yaml


def read_table_request(path: pathlib.Path, database: str, bucket: str) -> dict:
    """Fill ${DATABASE} and ${BUCKET}, and leave ${event_date} and ${load_date} for Athena."""
    text = string.Template(path.read_text()).safe_substitute(DATABASE=database, BUCKET=bucket)
    return yaml.safe_load(text)


def get_table_or_none(glue, database: str, name: str) -> dict | None:
    try:
        return glue.get_table(DatabaseName=database, Name=name)['Table']
    except glue.exceptions.EntityNotFoundException:
        return None


def fields_the_file_sets(value_in_glue: Any, value_in_file: Any) -> Any:
    """The part of value_in_glue that the file sets, so a field Glue adds itself never counts as a difference."""
    if isinstance(value_in_glue, dict) and isinstance(value_in_file, dict):
        return map_keys_the_file_sets(value_in_glue, value_in_file)
    if isinstance(value_in_glue, list) and isinstance(value_in_file, list):
        return list_items_the_file_sets(value_in_glue, value_in_file)
    return value_in_glue


def map_keys_the_file_sets(map_in_glue: dict, map_in_file: dict) -> dict:
    kept = {}
    for key, value_in_file in map_in_file.items():
        value_in_glue = map_in_glue.get(key)
        if key == 'Parameters':
            kept[key] = every_parameter_in_glue(value_in_glue, value_in_file)
        else:
            kept[key] = fields_the_file_sets(value_in_glue, value_in_file)
    return kept


def every_parameter_in_glue(parameters_in_glue: dict | None, parameters_in_file: dict) -> dict | None:
    """Keep a parameter set outside the file, so it shows as a difference. The file's parameters come first, in its order."""
    if parameters_in_glue is None:
        return None
    kept = {}
    for key in parameters_in_file:
        kept[key] = parameters_in_glue.get(key)
    for key, value in parameters_in_glue.items():
        if key not in parameters_in_file:
            kept[key] = value
    return kept


def list_items_the_file_sets(list_in_glue: list, list_in_file: list) -> list:
    """Pair the items by position. An item past the end of the file's list stays whole, so an extra column shows."""
    kept = []
    for position, item_in_glue in enumerate(list_in_glue):
        if position < len(list_in_file):
            kept.append(fields_the_file_sets(item_in_glue, list_in_file[position]))
        else:
            kept.append(item_in_glue)
    return kept


def as_yaml_lines(value: Any) -> list[str]:
    return yaml.safe_dump(value, sort_keys=False, width=200).splitlines(keepends=True)


def print_table_diff(table_in_glue: dict, table_in_file: dict, name: str, path: pathlib.Path) -> None:
    diff_lines = difflib.unified_diff(
        as_yaml_lines(table_in_glue),
        as_yaml_lines(table_in_file),
        fromfile=f'{name} in Glue',
        tofile=str(path),
    )
    sys.stdout.writelines(diff_lines)


def apply_table(glue, path: pathlib.Path, database: str, bucket: str, dry_run: bool) -> None:
    table_request = read_table_request(path, database, bucket)
    table_in_file = table_request['TableInput']
    name = table_in_file['Name']
    table_in_glue = get_table_or_none(glue, table_request['DatabaseName'], name)

    if table_in_glue is None:
        print(f'{name}: create')
        if not dry_run:
            glue.create_table(**table_request)
        return

    glue_fields_the_file_sets = fields_the_file_sets(table_in_glue, table_in_file)
    if glue_fields_the_file_sets == table_in_file:
        print(f'{name}: no changes')
        return

    print_table_diff(glue_fields_the_file_sets, table_in_file, name, path)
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
