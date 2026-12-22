#!/usr/bin/env bash
#
# Rebuild and (re)install the discodb Python extension locally for testing.
#
# Uses the default "monolith" build (setup.py -> setup_monolith.py), which
# compiles the C sources directly into the extension and only needs a
# system-wide libcmph. See README.md for the libcmph install command.
#
# Override the interpreter with:  PYTHON=python3.12 ./scripts/dev-install.sh
#
set -euo pipefail

PYTHON="${PYTHON:-python3}"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

echo "==> Using interpreter: $("$PYTHON" -c 'import sys; print(sys.executable)')"

echo "==> Ensuring build tooling is present"
"$PYTHON" -m pip install --quiet --upgrade build wheel

echo "==> Removing stale build artifacts"
rm -rf build dist ./*.egg-info python/*.egg-info

echo "==> Building wheel"
"$PYTHON" -m build --wheel

echo "==> Installing wheel (force reinstall, no deps)"
"$PYTHON" -m pip install --force-reinstall --no-deps dist/*.whl

echo "==> Smoke test"
"$PYTHON" - <<'PY'
from discodb import DiscoDB, Q
db = DiscoDB({b'A': [b'B', b'C'], b'B': b'D'})
assert sorted(db.query(Q.parse('A | B'))) == [b'B', b'C', b'D']
import discodb
print("OK:", discodb.__file__)
PY

echo "==> Done. To remove it again: ./scripts/dev-uninstall.sh"