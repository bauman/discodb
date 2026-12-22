#!/usr/bin/env bash
#
# Uninstall the locally installed discodb Python extension.
#
# Note: the PyPI/distribution name is "pydiscodb" even though the import
# name is "discodb", so that is what pip must uninstall.
#
# Override the interpreter with:  PYTHON=python3.12 ./scripts/dev-uninstall.sh
#
set -euo pipefail

PYTHON="${PYTHON:-python3}"

echo "==> Using interpreter: $("$PYTHON" -c 'import sys; print(sys.executable)')"

echo "==> Uninstalling pydiscodb"
"$PYTHON" -m pip uninstall -y pydiscodb

echo "==> Verifying it is gone"
if "$PYTHON" -c "import discodb" 2>/dev/null; then
    echo "WARNING: 'import discodb' still succeeds (another copy may be installed)" >&2
    exit 1
else
    echo "OK: 'import discodb' now fails as expected"
fi