"""
Alternative build: link discodb._discodb against an already-installed
libdiscodb, rather than compiling src/*.c into the extension.

Use this only when libdiscodb is installed system-wide (`cmake --install`).
The default build is setup_monolith.py, which setup.py points at; this variant
is not what the wheels are built with.

libcmph is located exactly as in setup_monolith.py -- see that file's docstring.
"""
import os
import subprocess
from pathlib import Path

from setuptools import setup, Extension

HERE = Path(__file__).parent


def cmph_dirs():
    """Return (include_dirs, library_dirs) for libcmph.

    CMPH_PREFIX wins, then cmph.pc via pkg-config, then the usual prefixes.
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
            sources=['python/discodbmodule.c'],
            libraries=["cmph", "discodb"],
            library_dirs=cmph_libdirs,
            include_dirs=[str(HERE / "src")] + cmph_includes,
        )
    ]
)
