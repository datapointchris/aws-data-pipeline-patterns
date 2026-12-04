import gzip

import polars as pl
import pytest

from load_gz_csv_table import convert_csv_to_parquet
from load_gz_csv_table import decompress

VENDOR_CSV = 'customer_id,name,zip\n00042,"Smith, Jane",02134\n00043,"Line one\nline two",N/A\n'


def write_gzip(path, text):
    with gzip.open(path, 'wt', newline='') as gzip_file:
        gzip_file.write(text)


def test_gzip_csv_loads_as_all_string_parquet(tmp_path):
    write_gzip(tmp_path / 'customers.csv.gz', VENDOR_CSV)

    decompress(tmp_path / 'customers.csv.gz', tmp_path / 'customers.csv')
    convert_csv_to_parquet(tmp_path / 'customers.csv', tmp_path / 'customers.parquet', ['customer_id', 'name', 'zip'])

    loaded = pl.read_parquet(tmp_path / 'customers.parquet')
    assert loaded.schema == {'customer_id': pl.String, 'name': pl.String, 'zip': pl.String}
    assert loaded.rows() == [('00042', 'Smith, Jane', '02134'), ('00043', 'Line one\nline two', 'N/A')]


def test_reordered_header_fails_rather_than_mislabeling_columns(tmp_path):
    (tmp_path / 'customers.csv').write_text('name,customer_id,zip\n"Smith, Jane",00042,02134\n')

    with pytest.raises(ValueError, match='has the header'):
        convert_csv_to_parquet(tmp_path / 'customers.csv', tmp_path / 'customers.parquet', ['customer_id', 'name', 'zip'])

    assert not (tmp_path / 'customers.parquet').exists()
