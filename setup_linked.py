"""
Alternative build: link discodb._discodb against an already-built libdiscodb,
rather than compiling src/*.c into the extension.

Use this when you have built the C library separately and want the wrapper to
link it instead of recompiling the sources. The default build is
setup_monolith.py, which setup.py points at; this variant is not what the
released wheels are built with.

Both libraries are located by cmph_build (see that module for the full search
order). DISCODB_PREFIX and CMPH_PREFIX win if set; otherwise a CMake build tree
in this repo is used, so the usual flow needs no variables at all:

    cmake -S . -B cmake-build -DCMAKE_INSTALL_PREFIX=$PWD/cmake-build/usr
    cmake --build cmake-build && cmake --install cmake-build
    python3 setup_linked.py bdist_wheel

`cmake --install` is required here, unlike the monolith build: the install
prefix is what carries discodb.h, libdiscodb and -- because cmake/Cmph.cmake
installs them alongside -- cmph.h and libcmph.

An -rpath is recorded for any non-system prefix, without which the extension
links cleanly and then fails on import because neither library is on the
loader's default search path.
"""
import os
import sys
from pathlib import Path

# PEP 517 build isolation does not put the project root on sys.path, so the
# shared helper must be made importable before importing it.
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import cmph_build

from setuptools import setup, Extension

HERE = Path(__file__).parent

cmph_includes, cmph_libdirs, cmph_origin = cmph_build.find_cmph(str(HERE))
ddb_includes, ddb_libdirs, ddb_origin = cmph_build.find_discodb(str(HERE))

# De-duplicated: both usually resolve to the same prefix.
library_dirs = list(dict.fromkeys(cmph_libdirs + ddb_libdirs))
include_dirs = list(dict.fromkeys([str(HERE / "src")] + cmph_includes + ddb_includes))
link_args = cmph_build.rpath_args(library_dirs)

cmph_build.report("cmph", cmph_origin, cmph_includes, cmph_libdirs, [])
cmph_build.report("discodb", ddb_origin, ddb_includes, ddb_libdirs, link_args)

setup(
    ext_modules=[
        Extension(
            'discodb._discodb',
            sources=['python/discodbmodule.c'],
            libraries=["cmph", "discodb"],
            library_dirs=library_dirs,
            include_dirs=include_dirs,
            extra_link_args=link_args,
        )
    ]
)
