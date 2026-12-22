"""
Default build: compile all of src/*.c straight into discodb._discodb, so the
extension needs no system-wide libdiscodb -- only libcmph.

This is what `python3 -m build` and the cibuildwheel wheel builds use.
setup.py is a symlink to this file. See setup_linked.py for the variant that
links against an installed libdiscodb instead.

libcmph is located by cmph_dirs() below. In CI it is built from upstream source
into /usr/local by scripts/build-cmph.sh (cibuildwheel's before-all), which is
already on the compiler's default search path; CMPH_PREFIX covers the case
where it was installed somewhere else:

    ./scripts/build-cmph.sh --prefix=/tmp/cmph
    CMPH_PREFIX=/tmp/cmph python3 -m build
"""
import glob
import os
import subprocess
from pathlib import Path

from setuptools import setup, Extension

HERE = Path(__file__).parent


def cmph_dirs():
    """Return (include_dirs, library_dirs) for libcmph.

    CMPH_PREFIX wins, then cmph.pc via pkg-config, then the usual prefixes.
    Each is only a hint -- an empty result is fine when libcmph sits somewhere
    the compiler already searches, such as /usr/local.
    """
    prefix = os.environ.get("CMPH_PREFIX")
    if prefix:
        return [os.path.join(prefix, "include")], [os.path.join(prefix, "lib")]

    try:
        cflags = subprocess.run(["pkg-config", "--cflags-only-I", "cmph"],
                                capture_output=True, text=True, check=True).stdout
        libs = subprocess.run(["pkg-config", "--libs-only-L", "cmph"],
                              capture_output=True, text=True, check=True).stdout
        includes = [f[2:] for f in cflags.split() if f.startswith("-I")]
        libdirs = [f[2:] for f in libs.split() if f.startswith("-L")]
        if includes or libdirs:
            return includes, libdirs
    except (OSError, subprocess.CalledProcessError):
        pass

    # Homebrew does not install into a default search path on Apple silicon.
    return ["/opt/homebrew/include"], ["/opt/homebrew/lib"]


cmph_includes, cmph_libdirs = cmph_dirs()

setup(
    ext_modules=[
        Extension(
            'discodb._discodb',
            sources=['python/discodbmodule.c'] + glob.glob("src/*.c"),
            libraries=["cmph"],
            library_dirs=cmph_libdirs,
            include_dirs=[str(HERE / "src")] + cmph_includes,
        )
    ]
)
