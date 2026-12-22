#!/usr/bin/env bash
#
# Build and install the pinned upstream CMPH release from source.
#
# CMPH (LGPL) is not vendored into this repository: this script fetches the
# tarball straight from the upstream project, checks it against the SHA-256
# pinned in cmph.pin, and installs a *shared* libcmph into --prefix.
#
# This is what the wheel builds use (cibuildwheel's before-all, see
# pyproject.toml), because those go through setuptools rather than CMake and so
# cannot use cmake/Cmph.cmake. Both readers take their version and hash
# from cmph.pin, so the two paths always build the same release.
#
# Distro packages are deliberately not used: no cmph exists for aarch64 in
# either EPEL or remi, so building from source is the only way to get a
# manylinux aarch64 wheel at all.
#
#   ./scripts/build-cmph.sh [--prefix DIR]
#
# On macOS, set CMPH_ARCHS to build a multi-architecture libcmph, e.g.
# CMPH_ARCHS="arm64 x86_64" for a library that satisfies arm64, x86_64 and
# universal2 wheel builds from a single run. Set MACOSX_DEPLOYMENT_TARGET too
# when the result will be bundled into a wheel -- otherwise the library records
# the building machine's macOS version as its minimum and delocate rejects it.
#
set -euo pipefail

PREFIX="/usr/local"
while [ $# -gt 0 ]; do
    case "$1" in
        --prefix) PREFIX="$2"; shift 2 ;;
        --prefix=*) PREFIX="${1#*=}"; shift ;;
        *) echo "unknown argument: $1" >&2; exit 2 ;;
    esac
done

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# cmph.pin is the single source of truth, shared with cmake/Cmph.cmake.
# shellcheck source=../cmph.pin
. "$REPO_ROOT/cmph.pin"
: "${CMPH_VERSION:?cmph.pin did not define CMPH_VERSION}"
: "${CMPH_SHA256:?cmph.pin did not define CMPH_SHA256}"

TARBALL="cmph-${CMPH_VERSION}.tar.gz"
URL="https://downloads.sourceforge.net/project/cmph/v${CMPH_VERSION}/${TARBALL}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

echo "==> Fetching CMPH ${CMPH_VERSION} from upstream"
if command -v curl >/dev/null 2>&1; then
    curl -fsSL --retry 3 --retry-delay 5 -o "$WORK/$TARBALL" "$URL"
else
    wget -q -O "$WORK/$TARBALL" "$URL"
fi

echo "==> Verifying SHA-256"
# sha256sum on Linux, shasum on macOS.
if command -v sha256sum >/dev/null 2>&1; then
    echo "${CMPH_SHA256}  $WORK/$TARBALL" | sha256sum -c -
else
    echo "${CMPH_SHA256}  $WORK/$TARBALL" | shasum -a 256 -c -
fi

echo "==> Building (prefix: $PREFIX)"
tar xzf "$WORK/$TARBALL" -C "$WORK"
cd "$WORK/cmph-${CMPH_VERSION}"

# A multi-arch build needs the -arch flags on both the compile and link steps,
# and dependency tracking off -- autotools cannot generate depfiles for more
# than one architecture at a time.
CONFIGURE_FLAGS=(--prefix="$PREFIX" --disable-static --enable-shared --with-pic --disable-dependency-tracking)
if [ -n "${CMPH_ARCHS:-}" ]; then
    arch_flags=""
    for arch in $CMPH_ARCHS; do
        arch_flags="$arch_flags -arch $arch"
    done
    echo "==> Multi-arch build:$arch_flags"
    export CFLAGS="${CFLAGS:-} $arch_flags"
    export CXXFLAGS="${CXXFLAGS:-} $arch_flags"
    export LDFLAGS="${LDFLAGS:-} $arch_flags"
fi

./configure "${CONFIGURE_FLAGS[@]}"
make
make install

# So the freshly installed libcmph.so is resolvable when the wheel's test phase
# imports the extension. Harmless where /usr/local/lib is already configured.
if command -v ldconfig >/dev/null 2>&1; then
    ldconfig || true
fi

# Keep CMPH's license next to the library, and inside the repo where the wheel
# build can package it.
#
# This matters because a wheel ALWAYS redistributes CMPH: auditwheel/delocate
# vendor every non-system shared library into the wheel, no matter whether this
# script built libcmph or it came from a distro package. There is no wheel
# configuration that avoids shipping it, so the honest thing is to ship its
# license alongside it rather than pretend otherwise.
# All three: COPYING states that cmph is dual licensed LGPL-2 / MPL-1.1 and
# points at the other two files, so shipping it alone would be incomplete.
echo "==> Installing CMPH license texts"
install -d "$PREFIX/share/licenses/cmph"
install -m 644 COPYING LGPL-2 MPL-1.1 "$PREFIX/share/licenses/cmph/"

# Picked up by license-files in pyproject.toml, which lands them in the wheel's
# .dist-info/licenses/. Generated at build time, so they are gitignored.
install -m 644 COPYING "$REPO_ROOT/CMPH-COPYING.txt"
install -m 644 LGPL-2 "$REPO_ROOT/CMPH-LGPL-2.txt"
install -m 644 MPL-1.1 "$REPO_ROOT/CMPH-MPL-1.1.txt"

echo "==> Installed CMPH ${CMPH_VERSION}:"
ls -l "$PREFIX"/lib/libcmph* "$PREFIX"/include/cmph.h
