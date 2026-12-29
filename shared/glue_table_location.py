"""Name a vendor table's snapshots table, find one load's folder in it, and point the current table there.

The snapshots table, such as customers_snapshots, is defined in schemas/ and holds every load, one
load_date partition each. Its storage.location.template parameter is where that file declares the
partition's folder, and every reader here fills that template rather than rebuilding the path.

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


def load_partition_location(snapshots_table: dict, load_date: str) -> str:
    """The s3:// folder of one load, from the Glue table's own storage.location.template."""
    return snapshots_table['Parameters']['storage.location.template'].replace('${load_date}', load_date)


def point_current_table_at_load(glue: Any, database: str, table: str, load_date: str) -> None:
    """Create or update table with its snapshots table's columns, at the load_date partition's folder.

    The update passes the current table's VersionId, so it fails with ConcurrentModificationException
    when anything changed the table after the read, rather than overwriting that change.
    """
    snapshots = glue.get_table(DatabaseName=database, Name=snapshots_table_name(table))['Table']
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
