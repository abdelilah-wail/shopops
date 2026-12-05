#!/usr/bin/env bash
# Package lambda/incident_handler/handler.py into a zip artifact for Terraform.
# The generated zip is gitignored and never committed.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
SRC_DIR="${PROJECT_ROOT}/lambda/incident_handler"
BUILD_DIR="${SRC_DIR}/build"
ZIP_PATH="${BUILD_DIR}/incident_handler.zip"

if ! command -v zip >/dev/null 2>&1; then
  echo "ERROR: 'zip' command is required." >&2
  exit 1
fi

mkdir -p "${BUILD_DIR}"
rm -f "${ZIP_PATH}"

(
  cd "${SRC_DIR}"
  zip -X -q "${ZIP_PATH}" handler.py
)

echo "Built Lambda package: ${ZIP_PATH}"
ls -lh "${ZIP_PATH}"
