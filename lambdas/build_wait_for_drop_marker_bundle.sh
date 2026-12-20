#!/usr/bin/env bash
# Build the wait-for-drop-marker Lambda's bundle into infra/.build/wait_for_drop_marker, which
# infra/lambda_wait_for_drop_marker.tf zips. Run it before every terraform plan.
#
# The durable execution SDK is installed into the bundle rather than taken from the runtime, so a
# runtime update cannot change the SDK underneath a suspended execution.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
bundle_dir="$repo_root/infra/.build/wait_for_drop_marker"

rm -rf "$bundle_dir"
mkdir -p "$bundle_dir"

uv pip install \
  --quiet \
  --target "$bundle_dir" \
  --python-version "$(cat "$repo_root/lambda_and_container_python_version")" \
  --python-platform x86_64-manylinux2014 \
  --only-binary :all: \
  --requirement "$repo_root/lambdas/wait_for_drop_marker_requirements.txt"

cp "$repo_root/lambdas/wait_for_drop_marker.py" "$bundle_dir/"
cp "$repo_root"/shared/*.py "$bundle_dir/"

echo "built $bundle_dir"
