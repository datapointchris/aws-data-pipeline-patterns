# /// script
# requires-python = ">=3.11"
# dependencies = ["boto3", "pyyaml"]
# ///
"""Make each Glue table match its file in schemas/, creating it when it does not exist.

uv run apply_glue_tables.py --database <glue database> --lake-bucket <lake bucket> [--dry-run]
"""

import argparse
import difflib
import pathlib
import string
import sys
from typing import Any

import boto3
import yaml


def read_table_request(path: pathlib.Path, database: str, lake_bucket: str) -> dict:
    """Fill ${DATABASE} and ${LAKE_BUCKET}, and leave ${event_date} and ${load_date} for Athena."""
    text = string.Template(path.read_text()).safe_substitute(DATABASE=database, LAKE_BUCKET=lake_bucket)
    return yaml.safe_load(text)


def get_table_or_none(glue, database: str, name: str) -> dict | None:
    try:
        return glue.get_table(DatabaseName=database, Name=name)['Table']
    except glue.exceptions.EntityNotFoundException:
        return None


def shaped_like(current: Any, wanted: Any, key: str | None = None) -> Any:
    """Keep only the fields the file sets, plus every key of a Parameters map, so Glue's own fields never differ."""
    if isinstance(current, dict) and isinstance(wanted, dict):
        extra_keys = [k for k in current if k not in wanted] if key == 'Parameters' else []
        return {k: shaped_like(current.get(k), wanted.get(k), k) for k in [*wanted, *extra_keys]}
    if isinstance(current, list) and isinstance(wanted, list):
        return [shaped_like(c, w, key) for c, w in zip(current, wanted, strict=False)] + current[len(wanted) :]
    return current


def as_yaml_lines(value: Any) -> list[str]:
    return yaml.safe_dump(value, sort_keys=False, width=200).splitlines(keepends=True)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--database', required=True, help='The Glue database, such as vendor_pipeline_dev.')
    parser.add_argument('--lake-bucket', required=True, help='The bucket the tables read, such as example-lake-dev.')
    parser.add_argument('--schemas', type=pathlib.Path, default=pathlib.Path('schemas'), help='The directory of table files.')
    parser.add_argument('--dry-run', action='store_true', help='Print what would change, and change nothing.')
    arguments = parser.parse_args()

    glue = boto3.client('glue')
    for path in sorted(arguments.schemas.glob('*.yaml')):
        request = read_table_request(path, arguments.database, arguments.lake_bucket)
        wanted = request['TableInput']
        name = wanted['Name']
        current = get_table_or_none(glue, request['DatabaseName'], name)

        if current is None:
            print(f'{name}: create')
            if not arguments.dry_run:
                glue.create_table(**request)
            continue

        current = shaped_like(current, wanted)
        if current == wanted:
            print(f'{name}: no changes')
            continue

        sys.stdout.writelines(difflib.unified_diff(as_yaml_lines(current), as_yaml_lines(wanted), f'{name} in Glue', str(path)))
        if not arguments.dry_run:
            glue.update_table(**request)
            print(f'{name}: updated')


if __name__ == '__main__':
    main()
