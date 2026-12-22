"""Decide whether a vendor CSV's header matches its table's columns in the Glue Catalog.

The header check and the Polars load both ask header_problem, so a file that passes the check is
not refused later by the load over its header. Names are compared exactly as the file spells them.
A name padded with a space is a different name, because the load writes the file's own names into
the Parquet, and Athena reads Parquet columns by name.

Written for Python 3.9, because the Glue Python shell job imports it.
"""

from typing import Optional


def header_problem(expected: list, actual: list) -> Optional[str]:
    """Describe how a file's header differs from the catalog, or return None when they match."""
    if actual == expected:
        return None
    missing = [column for column in expected if column not in actual]
    extra = [column for column in actual if column not in expected]
    if missing or extra:
        return f'missing {missing}, extra {extra}'
    return f'the same columns in another order: {actual}'
