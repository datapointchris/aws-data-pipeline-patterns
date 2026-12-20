# Build from the repository root, so the image can copy the modules in shared/. The Python version
# comes from lambda_and_container_python_version, which the Lambdas' runtime reads too:
#
#   docker build -f containers/load_gz_csv_table/Dockerfile \
#     --build-arg PYTHON_VERSION="$(cat lambda_and_container_python_version)" -t load-gz-csv-table .

ARG PYTHON_VERSION
FROM python:${PYTHON_VERSION}-slim

# Without this, Python buffers stdout, and a task that dies loses its last log lines.
ENV PYTHONUNBUFFERED=1

WORKDIR /app

COPY containers/load_gz_csv_table/requirements.txt .
RUN pip install --no-cache-dir --requirement requirements.txt

COPY shared/ .
COPY containers/load_gz_csv_table/load_gz_csv_table.py .

USER nobody

ENTRYPOINT ["python", "load_gz_csv_table.py"]
