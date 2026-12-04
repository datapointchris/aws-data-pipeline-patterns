# Build from the repository root, so the image can copy the shared logger:
#
#   docker build -f containers/load_gz_csv_table/Dockerfile -t load-gz-csv-table .

FROM python:3.13-slim

# Without this, Python buffers stdout, and a task that dies loses its last log lines.
ENV PYTHONUNBUFFERED=1

WORKDIR /app

COPY containers/load_gz_csv_table/requirements.txt .
RUN pip install --no-cache-dir --requirement requirements.txt

COPY pipeline_event_logger.py .
COPY containers/load_gz_csv_table/load_gz_csv_table.py .

USER nobody

ENTRYPOINT ["python", "load_gz_csv_table.py"]
