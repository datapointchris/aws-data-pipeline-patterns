"""A Glue Spark job: check one table's freshly loaded partition against the Glue Catalog, and count its rows.

It runs after the ECS load in the per-table state machine. It reads the partition by its path,
because Spark ignores Athena's partition projection, so reading through the catalog would find no
partitions.

With log_level DEBUG it also counts nulls in every column. That is a full scan of the partition,
so it runs only behind pipeline_logger.debug_enabled.
"""

import sys

import boto3
from awsglue.utils import getResolvedOptions
from pyspark.sql import SparkSession
from pyspark.sql import functions as sf

from dataframe_catalog_check import check_dataframe_matches_catalog
from glue_table_location import load_partition_location
from glue_table_location import snapshots_table_name
from pipeline_event_logger import PipelineEventLogger


def main() -> None:
    optional_arguments = [name for name in ('run_id', 'log_level') if f'--{name}' in sys.argv]
    arguments = getResolvedOptions(sys.argv, ['table', 'load_date', 'glue_database', 'pipeline_events_bucket', *optional_arguments])

    s3 = boto3.client('s3')
    glue = boto3.client('glue')
    pipeline_logger = PipelineEventLogger(
        s3, arguments['pipeline_events_bucket'], arguments.get('run_id'), 'check-loaded-partition', arguments.get('log_level')
    )
    try:
        check_loaded_partition(SparkSession.builder.getOrCreate(), glue, pipeline_logger, arguments)
    except Exception:
        pipeline_logger.exception('partition check failed', table=arguments['table'])
        raise


def check_loaded_partition(spark: SparkSession, glue, pipeline_logger: PipelineEventLogger, arguments: dict) -> None:
    table = arguments['table']
    snapshots_table = snapshots_table_name(table)
    snapshots = glue.get_table(DatabaseName=arguments['glue_database'], Name=snapshots_table)['Table']
    partition_path = load_partition_location(snapshots, arguments['load_date'])

    partition = spark.read.parquet(partition_path)
    check_dataframe_matches_catalog(partition, glue, arguments['glue_database'], snapshots_table)

    rows = partition.count()
    if rows == 0:
        raise ValueError(f'{partition_path} holds no rows')
    pipeline_logger.info('loaded partition checked', table=table, load_date=arguments['load_date'], rows=rows)

    if pipeline_logger.debug_enabled:
        null_counts = partition.select(
            [sf.count(sf.when(sf.col(column).isNull(), 1)).alias(column) for column in partition.columns]
        ).first()
        pipeline_logger.debug('null counts per column', table=table, null_counts=null_counts.asDict())


if __name__ == '__main__':
    main()
