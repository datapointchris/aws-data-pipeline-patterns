"""Check a Spark DataFrame against its table in the Glue Catalog before writing to or trusting it.

schemas/ holds every table definition, and no job creates or alters a table. A job that writes or
reads Parquet therefore compares its DataFrame with the catalog first. Athena reads Parquet columns
by name, so a missing or retyped column surfaces only when someone queries it. This check fails the
job at the write instead.

Only the data columns are compared. A partition column comes from the object's path, not from
inside the file, so a DataFrame read from one partition's path never holds it.
"""


def check_dataframe_matches_catalog(dataframe, glue, database: str, table: str) -> None:
    """Fail unless the DataFrame has exactly the catalog table's data columns, with the same types.

    Raises:
        ValueError: Naming every missing, extra and retyped column.
    """
    catalog_table = glue.get_table(DatabaseName=database, Name=table)['Table']
    expected = {column['Name']: column['Type'] for column in catalog_table['StorageDescriptor']['Columns']}
    actual = {field.name.lower(): field.dataType.simpleString() for field in dataframe.schema.fields}
    if actual == expected:
        return

    missing = sorted(set(expected) - set(actual))
    extra = sorted(set(actual) - set(expected))
    retyped = sorted(
        f'{name} is {actual[name]}, the catalog says {expected[name]}'
        for name in set(expected) & set(actual)
        if actual[name] != expected[name]
    )
    raise ValueError(
        f'The DataFrame does not match {database}.{table} in the Glue Catalog.\n'
        f'  missing: {missing}\n'
        f'  extra:   {extra}\n'
        f'  retyped: {retyped}\n'
        f'If the change is intended, change schemas/{table}.yaml and run apply_glue_tables.py first.'
    )
