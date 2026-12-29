"""Name and read a vendor table's snapshots table, find one load's folder in it, and point the current table there.

The snapshots table, such as customers_snapshots, is defined in schemas/ and holds every load, one
load_date partition each. Its storage.location.template parameter is where that file declares the
partition's folder, and every reader here fills that template rather than rebuilding the path.

Every job reads the snapshots table's Glue definition through read_snapshots_table, so each one
gets the same load_date check before it trusts the folder.

The current table, such as customers, is not in schemas/. Each load creates or updates it here from
the snapshots table's definition, so its columns come from that one file, and its Location is the
newest load's folder.

Written for Python 3.9, because the Glue Python shell job imports it.
"""

from typing import Any

PARTITION_PROJECTION_PARAMETERS = ('projection.', 'storage.location.template')
"""Parameters that describe the snapshots table's partitions. The current table has no partitions."""


SNAPSHOTS_TABLE_SUFFIX = '_snapshots'
"""Ends a snapshots table's name and its schemas/ file's stem. apply_glue_tables.py strips it from the
stem to fill the vendor table's name into the file."""


def snapshots_table_name(table: str) -> str:
    """The table holding every load of a vendor table, as schemas/<table>_snapshots.yaml names it."""
    return f'{table}{SNAPSHOTS_TABLE_SUFFIX}'


def read_snapshots_table(glue: Any, database: str, table: str) -> dict:
    """The Glue definition of table's snapshots table, checked to be partitioned by load_date alone.

    Raises:
        ValueError: The snapshots table has other partition keys, so no load_date folder is its partition.
    """
    snapshots_table = snapshots_table_name(table)
    definition = glue.get_table(DatabaseName=database, Name=snapshots_table)['Table']
    partition_keys = [key['Name'] for key in definition.get('PartitionKeys', [])]
    if partition_keys != ['load_date']:
        raise ValueError(
            f'{database}.{snapshots_table} is partitioned by {partition_keys}, and the pipeline reads and writes load_date partitions'
        )
    return definition


def snapshots_column_names(snapshots_table: dict) -> list:
    """The data column names of a snapshots table's definition, in its declared order."""
    return [column['Name'] for column in snapshots_table['StorageDescriptor']['Columns']]


def load_partition_location(snapshots_table: dict, load_date: str) -> str:
    """The s3:// folder of one load, from the Glue table's own storage.location.template."""
    return snapshots_table['Parameters']['storage.location.template'].replace('${load_date}', load_date)


def load_partition_bucket_and_prefix(snapshots_table: dict, load_date: str) -> tuple[str, str]:
    """The bucket and key prefix of one load's folder, for S3 calls that take them apart."""
    bucket, _, prefix = load_partition_location(snapshots_table, load_date)[len('s3://') :].partition('/')
    return bucket, prefix


def point_current_table_at_load(glue: Any, database: str, table: str, load_date: str) -> None:
    """Create or update table with its snapshots table's columns, at the load_date partition's folder.

    The update passes the current table's VersionId, so it fails with ConcurrentModificationException
    when anything changed the table after the read, rather than overwriting that change.
    """
    snapshots = read_snapshots_table(glue, database, table)
    storage = dict(snapshots['StorageDescriptor'])
    storage['Location'] = load_partition_location(snapshots, load_date)
    current_input = {
        'Name': table,
        'TableType': 'EXTERNAL_TABLE',
        'StorageDescriptor': storage,
        'Parameters': {
            name: value for name, value in snapshots.get('Parameters', {}).items() if not name.startswith(PARTITION_PROJECTION_PARAMETERS)
        },
    }
    try:
        current = glue.get_table(DatabaseName=database, Name=table)['Table']
    except glue.exceptions.EntityNotFoundException:
        glue.create_table(DatabaseName=database, TableInput=current_input)
        return
    glue.update_table(DatabaseName=database, TableInput=current_input, VersionId=current['VersionId'])
