discodb
=======

An efficient, immutable, persistent mapping from keys to *sets* of values.

Originally from Nokia Research Center. This fork builds with CMake, targets
Python 3.9+, and is published to PyPI as
[`pydiscodb`](https://pypi.org/project/pydiscodb/) (the `discodb` name was already
taken). The importable module is still `discodb`.

Dependency: libcmph
-------------------

DiscoDB needs **libcmph** (a minimal perfect hashing library, LGPL). It is
intentionally *not* vendored into this repository and is linked dynamically, to
keep DiscoDB's own license clean (see `DISCODB_LICENSING.txt`).

Nothing needs installing by hand. The pinned upstream release recorded in
`cmph.pin` is fetched from the [cmph project](https://sourceforge.net/projects/cmph/),
checked against a SHA-256, and built from source:

* the CMake build does it via `cmake/Cmph.cmake`;
* the wheel builds do it via `scripts/build-cmph.sh`.

Distro packages are deliberately not used. No cmph package exists for aarch64 in
either EPEL or remi, so building from source is the only way to produce a
manylinux aarch64 wheel at all, and doing it the same way everywhere keeps every
platform on identical library sources.

### Using a system libcmph instead

The CMake build takes `-Duse-system-cmph=ON`, which links a libcmph that is
already installed and downloads and builds nothing:

```bash
cmake -Duse-system-cmph=ON ..        # needs libcmph-dev / libcmph installed
```

For the Python build, point `CMPH_PREFIX` at it:

```bash
CMPH_PREFIX=/opt/homebrew python3 -m build
```

### What actually gets redistributed

DiscoDB itself is **BSD-3-Clause** — it derives from Nokia Research Center code
(copyright 2008), so those terms carry forward; see `DISCODB_LICENSING.txt`.
That is what the package declares (`license = "BSD-3-Clause"`).

cmph is separate, and dual licensed **LGPL-2 / MPL-1.1** (see `COPYING` in its
tarball).

**Every published wheel contains a copy of cmph.** auditwheel and delocate
vendor every non-system shared library into the wheel, so this holds no matter
where libcmph came from — the source build above, or a distro package found via
`CMPH_PREFIX`. Provenance changes where the bytes were compiled, not whether we
shipped them: once the wheel is uploaded, we have distributed cmph. There is no
wheel configuration that avoids this.

So the wheels do not pretend otherwise. The bundled library's license texts ride
along with it, in `pydiscodb-*.dist-info/licenses/CMPH-*`. If you redistribute
these wheels onward, you are redistributing cmph as well, and its terms come
with it — worth understanding before you vendor pydiscodb into something you
ship.

`-Duse-system-cmph=ON` is the one configuration that redistributes nothing, and
it applies to the **CMake build only**, never to wheels. It links a libcmph the
system already provides and installs no copy of it, which is what distro
packaging wants. The bundled CMake build, like the wheels, installs cmph's
license texts next to the library it installs (`share/licenses/cmph/`).

Either way the link is dynamic and cmph's sources are never committed here. The
full reasoning is in the comment at the top of `cmake/Cmph.cmake`.

Install (Python)
----------------

From PyPI:

```bash
pip3 install pydiscodb
```

From a checkout, the default `setup.py` (a symlink to `setup_monolith.py`) compiles
the C sources directly into the extension. It needs a libcmph to link against; if
you do not have one, build the pinned release first:

```bash
sudo ./scripts/build-cmph.sh        # installs into /usr/local
```

Then:

```bash
python3 -m build
python3 -m pip install dist/*.whl
```

For local development there are convenience wrappers that rebuild + reinstall (with a
smoke test) and remove the package:

```bash
./scripts/dev-install.sh      # clean, build, force-reinstall, smoke test
./scripts/dev-uninstall.sh    # pip uninstall pydiscodb and verify

# use a specific interpreter (e.g. a venv or a particular python):
PYTHON=python3.12 ./scripts/dev-install.sh
```

### Building the C library and the wrapper separately

If you build the C library with CMake first, the Python build finds the libcmph
CMake produced -- no environment variables needed:

```bash
cmake -S . -B cmake-build -DCMAKE_INSTALL_PREFIX=$PWD/cmake-build/usr
cmake --build cmake-build && cmake --install cmake-build
python3 -m build                       # picks up cmake-build/usr automatically
```

The build prints which libcmph it chose, so linking the wrong one is visible
rather than silent:

```
cmph: CMake build tree /path/to/repo/cmake-build/usr
    include: .../cmake-build/usr/include
    lib    : .../cmake-build/usr/lib
    rpath  : -Wl,-rpath,.../cmake-build/usr/lib
```

Search order is `CMPH_PREFIX`, then a CMake build tree in the repo, then
pkg-config, then Homebrew. An `-rpath` is recorded for any non-system prefix;
without it the extension links fine and then fails on `import discodb`, because
the staged libcmph is not on the loader's default search path.

`setup_linked.py` links the extension against an already-built `libdiscodb`
instead of compiling the C sources into it. It uses the same discovery, with
`DISCODB_PREFIX` alongside `CMPH_PREFIX`, so after the `cmake --install` above:

```bash
python3 setup_linked.py bdist_wheel      # both libraries from cmake-build/usr
```

This needs `cmake --install`, unlike the default build: the install prefix is
what carries `discodb.h`, `libdiscodb`, and -- because `cmake/Cmph.cmake`
installs them alongside -- `cmph.h` and `libcmph`.

Building the C library and CLI tools (CMake)
--------------------------------------------

```bash
mkdir cmake-build && cd cmake-build
cmake -DCMAKE_INSTALL_PREFIX=$(pwd)/usr -DCMAKE_BUILD_TYPE=Release ..
cmake --build .
cmake --install .
```

This produces `libdiscodb` plus the CLI tools `ddb_create`, `ddb_query`, `ddb_merge`,
and `ddb_invert`.

Build options:

| Option                   | Default | Effect                                                         |
| ------------------------ | ------- | -------------------------------------------------------------- |
| `-Duse-system-cmph=ON`   | off     | Link an installed libcmph instead of building the pinned release |
| `-Dlgpl-is-ok=ON`        | off     | Use the original LGPL `SuperFastHash` key hash                   |

`SuperFastHash` is off by default in favor of a permissively licensed alternative.

Testing
-------

```bash
# C tests (from the CMake build dir)
ctest

# Python tests (from python/util/)
python3 test.py          # unittest + doctests over the full Python API
pytest test_merge.py     # constructor / merge behavior
```

Releasing
---------

Pushing a `v*` tag builds every wheel plus an sdist and uploads them to PyPI:

```bash
# bump "version" in pyproject.toml first, then:
git tag v0.9.6
git push origin v0.9.6
```

`.github/workflows/release.yml` refuses to publish if the tag does not match the
`version` in `pyproject.toml`, since a PyPI upload cannot be replaced afterwards.
It then calls `wheels.yml` — the same workflow CI runs on every push — and
publishes the artifacts it produced.

Uploads use **PyPI Trusted Publishing** (OIDC): GitHub mints a short-lived
token for the job, so there is no API token in the repository secrets and
nothing to rotate.

One-time setup, on PyPI — pydiscodb → Manage → Publishing → add a publisher.
(It is a plain publisher, not a *pending* publisher; pending ones are for
projects that do not exist on PyPI yet.)

| Field             | Value                |
| ----------------- | -------------------- |
| Owner             | `bauman`             |
| Repository        | `discodb`            |
| Workflow filename | `release.yml`        |
| Environment       | `pypi`               |

And once on GitHub — the `pypi` environment named above has to exist, because
the `publish` job references it. It needs no secrets or variables in it; the
job requests the `id-token: write` permission that mints the OIDC token.

```bash
gh api -X PUT repos/bauman/discodb/environments/pypi
```

The two must agree: the workflow filename and environment name registered on
PyPI are matched against the token GitHub presents, so a rename on either side
breaks the upload until both are updated.

Usage
-----

```python
from discodb import DiscoDB, Q

# keys and values are bytes; each key maps to a set of values
db = DiscoDB({b'A': [b'B', b'C'], b'B': b'D', b'C': b'E'})

sorted(db[b'A'])                    # [b'B', b'C']
sorted(db.query(Q.parse('A | B')))  # [b'B', b'C', b'D']
sorted(db.query(Q.parse('*A')))     # values of A's values -> [b'D', b'E']

data = db.dumps()                   # serialize
DiscoDB.loads(data)                 # load (mmap-friendly, queried in place)
```

See the `doc/` directory and the docstring in `python/discodb/query.py` for the full
Boolean query language.