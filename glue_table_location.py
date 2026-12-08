"""Point a Glue table at a new snapshot's folder, and leave every other field as Glue holds it.

UpdateTable replaces the whole table, so this reads the table first and changes only
StorageDescriptor.Location. The columns and properties stay as apply_glue_tables.py set them from
schemas/. The table's file there sets the parameter location_set_by_load: "true", so
apply_glue_tables.py keeps the Location that this writes.
"""

from typing import Any


def point_table_at_snapshot(glue: Any, database: str, table_name: str, snapshot_location: str) -> None:
    """Set the table's Location to snapshot_location, a folder such as s3://<bucket>/scd2/customers/snapshot_date=2026-12-08/.

    GetTable returns fields that UpdateTable refuses, such as CreateTime and VersionId. Botocore's
    TableInput shape names the fields that UpdateTable takes, so only those are sent back. VersionId
    fails the update with ConcurrentModificationException when anything changed the table after the
    read, rather than overwriting that change.
    """
    table = glue.get_table(DatabaseName=database, Name=table_name)['Table']
    table_input_fields = glue.meta.service_model.shape_for('TableInput').members
    table_input = {field: value for field, value in table.items() if field in table_input_fields}
    table_input['StorageDescriptor']['Location'] = snapshot_location
    glue.update_table(DatabaseName=database, TableInput=table_input, VersionId=table['VersionId'])
