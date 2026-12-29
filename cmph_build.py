"""
Build-time dependency discovery shared by setup_monolith.py and setup_linked.py.

Both scripts have to locate libcmph -- and the linked build also libdiscodb --
and both have to emit an -rpath when those live outside the loader's default
search path. Keeping that in one place stops the two from drifting.

Imported through a sys.path shim in each setup script: PEP 517 build isolation
does not put the project root on sys.path, so a plain `import cmph_build` fails.

Resolution order, highest priority first:

  1. CMPH_PREFIX / DISCODB_PREFIX   -- explicit, always wins
  2. a CMake build tree in the repo -- so "build the C library, then the wrapper"
                                       works without setting anything
  3. pkg-config
  4. /opt/homebrew                  -- Apple silicon is not on a default path

Whatever is chosen is printed, because the failure this exists to prevent is a
*silent* one: picking up a system libcmph when you meant to use the one you just
built, and only noticing when the versions differ.
"""
import glob
import os
import subprocess

# Already searched by the dynamic loader. Emitting an -rpath for these is
# pointless, and baking /usr/local/lib into a released wheel risks the extension
# binding to an unrelated libcmph on someone else's machine.
SYSTEM_LIB_DIRS = frozenset([
    "/lib", "/lib64",
    "/usr/lib", "/usr/lib64",
    "/usr/local/lib", "/usr/local/lib64",
])

# Where cmake/Cmph.cmake puts things: the upstream build is staged under
# <build>/cmph/install, and `cmake --install` writes a prefix that carries both
# libcmph and (since the headers are installed too) cmph.h.
_BUILD_TREE_GLOBS = (
    "cmake-build*/usr",
    "cmake-build*/cmph/install",
    "build/usr",
    "build/cmph/install",
)


def _prefix_dirs(prefix):
    return [os.path.join(prefix, "include")], [os.path.join(prefix, "lib")]


def _pkg_config(module):
    """(include_dirs, library_dirs) from pkg-config, or (None, None)."""
    try:
        cflags = subprocess.run(["pkg-config", "--cflags-only-I", module],
                                capture_output=True, text=True, check=True).stdout
        libs = subprocess.run(["pkg-config", "--libs-only-L", module],
                              capture_output=True, text=True, check=True).stdout
    except (OSError, subprocess.CalledProcessError):
        return None, None
    includes = [f[2:] for f in cflags.split() if f.startswith("-I")]
    libdirs = [f[2:] for f in libs.split() if f.startswith("-L")]
    if includes or libdirs:
        return includes, libdirs
    return None, None


def _build_trees(root, header):
    """Repo-local CMake build prefixes providing `header`, most recent first."""
    found = []
    for pattern in _BUILD_TREE_GLOBS:
        found.extend(glob.glob(os.path.join(root, pattern)))
    usable = [p for p in found if os.path.isfile(os.path.join(p, "include", header))]
    return sorted(set(usable), key=os.path.getmtime, reverse=True)


def find_cmph(root):
    """Return (include_dirs, library_dirs, origin) for libcmph."""
    prefix = os.environ.get("CMPH_PREFIX")
    if prefix:
        inc, lib = _prefix_dirs(prefix)
        return inc, lib, "CMPH_PREFIX=%s" % prefix

    trees = _build_trees(root, "cmph.h")
    if trees:
        inc, lib = _prefix_dirs(trees[0])
        return inc, lib, "CMake build tree %s" % trees[0]

    inc, lib = _pkg_config("cmph")
    if inc or lib:
        return inc or [], lib or [], "pkg-config"

    return ["/opt/homebrew/include"], ["/opt/homebrew/lib"], "Homebrew fallback"


def find_discodb(root):
    """Return (include_dirs, library_dirs, origin) for an installed libdiscodb.

    Only used by setup_linked.py. Empty dirs are fine and mean "wherever the
    compiler already looks", which is the case for a system-wide install.
    """
    prefix = os.environ.get("DISCODB_PREFIX")
    if prefix:
        inc, lib = _prefix_dirs(prefix)
        return inc, lib, "DISCODB_PREFIX=%s" % prefix

    trees = _build_trees(root, "discodb.h")
    if trees:
        inc, lib = _prefix_dirs(trees[0])
        return inc, lib, "CMake build tree %s" % trees[0]

    return [], [], "system default search path"


def rpath_args(library_dirs):
    """-rpath flags so the extension can load its libraries at import time.

    Without this the separate-build flow compiles cleanly and then fails on
    `import discodb`: on macOS the staged libcmph carries an @rpath install name
    with no rpath to resolve it, and on Linux the soname is not found outside the
    default search path. System directories are skipped -- see SYSTEM_LIB_DIRS.
    """
    args = []
    for directory in library_dirs:
        resolved = os.path.abspath(directory)
        if resolved not in SYSTEM_LIB_DIRS and os.path.isdir(resolved):
            args.append("-Wl,-rpath,%s" % resolved)
    return args


def report(label, origin, include_dirs, library_dirs, extra_link_args):
    """Print the resolution, so a wrong pick is visible in the build log."""
    print("%s: %s" % (label, origin))
    if include_dirs:
        print("    include: %s" % " ".join(include_dirs))
    if library_dirs:
        print("    lib    : %s" % " ".join(library_dirs))
    if extra_link_args:
        print("    rpath  : %s" % " ".join(extra_link_args))
