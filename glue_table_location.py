"""Point a table, such as customers, at the newest load of its snapshots table, such as customers_snapshots.

The snapshots table is defined in schemas/ and holds every load, one load_date partition each. The
current table is not in schemas/. Each load creates or updates it here from the snapshots table's
definition, so its columns come from that one file, and its Location is the newest load's folder.
"""

from typing import Any

PARTITION_PROJECTION_PARAMETERS = ('projection.', 'storage.location.template')
"""Parameters that describe the snapshots table's partitions. The current table has no partitions."""


def point_current_table_at_load(glue: Any, database: str, snapshots_table: str, current_table: str, load_date: str) -> None:
    """Create or update current_table with snapshots_table's columns, at its load_date=<load_date>/ folder.

    The update passes the current table's VersionId, so it fails with ConcurrentModificationException
    when anything changed the table after the read, rather than overwriting that change.
    """
    snapshots = glue.get_table(DatabaseName=database, Name=snapshots_table)['Table']
    storage = dict(snapshots['StorageDescriptor'])
    storage['Location'] = f'{storage["Location"].rstrip("/")}/load_date={load_date}/'
    current_input = {
        'Name': current_table,
        'TableType': 'EXTERNAL_TABLE',
        'StorageDescriptor': storage,
        'Parameters': {
            name: value for name, value in snapshots.get('Parameters', {}).items() if not name.startswith(PARTITION_PROJECTION_PARAMETERS)
        },
    }
    try:
        current = glue.get_table(DatabaseName=database, Name=current_table)['Table']
    except glue.exceptions.EntityNotFoundException:
        glue.create_table(DatabaseName=database, TableInput=current_input)
        return
    glue.update_table(DatabaseName=database, TableInput=current_input, VersionId=current['VersionId'])
