"""
Default build: compile all of src/*.c straight into discodb._discodb, so the
extension needs no system-wide libdiscodb -- only libcmph.

This is what `python3 -m build` and the cibuildwheel wheel builds use.
setup.py is a symlink to this file. See setup_linked.py for the variant that
links against an installed libdiscodb instead.

libcmph is located by cmph_build.find_cmph(); that module documents the search
order. In short: CMPH_PREFIX wins, then a CMake build tree in this repo, then
pkg-config, then Homebrew. So after building the C library, the wrapper picks up
the libcmph CMake just built, with no variable to remember:

    cmake -S . -B cmake-build && cmake --build cmake-build
    python3 -m build

To force a particular one instead:

    CMPH_PREFIX=/opt/homebrew python3 -m build

The chosen source is printed during the build -- the failure worth avoiding here
is silently linking a system libcmph when you meant the one you just built.
"""
import glob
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
link_args = cmph_build.rpath_args(cmph_libdirs)
cmph_build.report("cmph", cmph_origin, cmph_includes, cmph_libdirs, link_args)

setup(
    ext_modules=[
        Extension(
            'discodb._discodb',
            sources=['python/discodbmodule.c'] + glob.glob("src/*.c"),
            libraries=["cmph"],
            library_dirs=cmph_libdirs,
            include_dirs=[str(HERE / "src")] + cmph_includes,
            extra_link_args=link_args,
        )
    ]
)
