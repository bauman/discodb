# Provides the imported target cmph::cmph, in one of two modes.
#
#   use-system-cmph=OFF (default)
#       Fetch the pinned upstream CMPH release (cmph.pin), verify its SHA-256,
#       build it from source, and ship the resulting shared library inside the
#       install tree.
#
#   use-system-cmph=ON
#       Link against a libcmph already installed on the system. Nothing is
#       downloaded, built, or installed.
#
# ---------------------------------------------------------------------------
# Why the default is to bundle
#
# There is no cmph package for aarch64 in either EPEL or remi, so a source
# build is the only way to produce a manylinux aarch64 build at all. Defaulting
# to bundling is what makes DiscoDB installable on every platform we ship to,
# and keeps them all on identical library sources.
#
# Licensing consequence
#
# CMPH is dual licensed LGPL-2 / MPL-1.1 (its COPYING file). Bundling it means
# we are *redistributing* CMPH, so a build made this way carries CMPH's terms
# along with it. That is the cost of the convenience, and we take it knowingly
# rather than work around it.
#
# Note this is unavoidable for the wheels, whatever this option is set to:
# auditwheel and delocate vendor every non-system shared library into the
# wheel, so a wheel built against a distro libcmph ships that libcmph just the
# same. Where the library was compiled is not what decides whether we
# distributed it -- uploading the wheel is. So the wheels own it, and carry
# CMPH's license texts in .dist-info/licenses/CMPH-* alongside the copy in
# pydiscodb.libs/.
#
# use-system-cmph=ON is the only configuration that redistributes nothing, and
# it reaches the CMake build alone: DiscoDB links a library the operating
# system already provides separately, and installs no copy of it. That is the
# right choice for distro packaging, where libcmph is packaged and updated on
# its own.
#
# Either way the link is dynamic, so the library remains replaceable, and CMPH
# sources are never committed to this repository. (Mechanics, not legal advice
# -- if that distinction matters to you, check it yourself.)
# ---------------------------------------------------------------------------
#
# scripts/build-cmph.sh is the equivalent of the bundled path for the wheel
# builds, which go through setuptools instead of CMake. Both read cmph.pin.

option(use-system-cmph
        "Link an already-installed libcmph instead of building the pinned upstream release"
        OFF)

if(use-system-cmph)

    # Locate an installed libcmph. cmph ships a pkg-config file, so prefer that
    # and fall back to a plain search.
    find_package(PkgConfig QUIET)
    if(PkgConfig_FOUND)
        pkg_check_modules(PC_CMPH QUIET cmph)
    endif()

    # Homebrew is not on the default search path on Apple silicon.
    if(APPLE)
        set(_cmph_extra_hints "/opt/homebrew/include" "/opt/homebrew/lib")
    endif()

    find_path(CMPH_INCLUDE_DIR
            NAMES cmph.h
            HINTS ${PC_CMPH_INCLUDEDIR} ${PC_CMPH_INCLUDE_DIRS} ${_cmph_extra_hints})
    find_library(CMPH_LIBRARY
            NAMES cmph
            HINTS ${PC_CMPH_LIBDIR} ${PC_CMPH_LIBRARY_DIRS} ${_cmph_extra_hints})

    if(NOT CMPH_INCLUDE_DIR OR NOT CMPH_LIBRARY)
        message(FATAL_ERROR
                "use-system-cmph=ON but no system libcmph was found.\n"
                "Install one (brew install libcmph / apt-get install libcmph-dev / "
                "apk add cmph-dev), point CMAKE_PREFIX_PATH at it, or drop the "
                "option to build the pinned upstream release instead.")
    endif()

    message(STATUS "CMPH: using system library ${CMPH_LIBRARY}")

    # A system libcmph may live somewhere the runtime linker does not search by
    # default (Homebrew, /usr/local, a custom prefix), so record where it was
    # found on the installed binaries.
    set(CMAKE_INSTALL_RPATH_USE_LINK_PATH TRUE)

    add_library(cmph::cmph SHARED IMPORTED GLOBAL)
    set_target_properties(cmph::cmph PROPERTIES
            IMPORTED_LOCATION "${CMPH_LIBRARY}"
            INTERFACE_INCLUDE_DIRECTORIES "${CMPH_INCLUDE_DIR}")

    # Deliberately no install() rule: the system library belongs to the system,
    # and copying it into our install tree is exactly the redistribution this
    # mode exists to avoid.

else()

    include(ExternalProject)

    # cmph.pin is the single source of truth for the version and hash.
    set(_cmph_pin "${CMAKE_CURRENT_LIST_DIR}/../cmph.pin")
    if(NOT EXISTS "${_cmph_pin}")
        message(FATAL_ERROR "cmph.pin not found at ${_cmph_pin}")
    endif()
    file(STRINGS "${_cmph_pin}" _cmph_version_line REGEX "^CMPH_VERSION=")
    file(STRINGS "${_cmph_pin}" _cmph_sha256_line REGEX "^CMPH_SHA256=")
    string(REGEX REPLACE "^CMPH_VERSION=" "" CMPH_VERSION "${_cmph_version_line}")
    string(REGEX REPLACE "^CMPH_SHA256=" "" CMPH_SHA256 "${_cmph_sha256_line}")
    if(NOT CMPH_VERSION OR NOT CMPH_SHA256)
        message(FATAL_ERROR "cmph.pin did not define both CMPH_VERSION and CMPH_SHA256")
    endif()
    message(STATUS "CMPH: building ${CMPH_VERSION} from upstream source "
            "(configure with -Duse-system-cmph=ON to link a system library instead)")

    set(CMPH_STAGE_DIR "${CMAKE_BINARY_DIR}/cmph")
    set(CMPH_INSTALL_DIR "${CMPH_STAGE_DIR}/install")
    set(CMPH_INCLUDE_DIR "${CMPH_INSTALL_DIR}/include")
    set(CMPH_LIBRARY_DIR "${CMPH_INSTALL_DIR}/lib")
    set(CMPH_LIBRARY
            "${CMPH_LIBRARY_DIR}/${CMAKE_SHARED_LIBRARY_PREFIX}cmph${CMAKE_SHARED_LIBRARY_SUFFIX}")

    # The imported target below names this directory before ExternalProject has
    # had a chance to create it, and CMake rejects include directories that do
    # not exist.
    file(MAKE_DIRECTORY "${CMPH_INCLUDE_DIR}")

    # On macOS the staged dylib is given an @rpath install name (below), so
    # nothing in the build tree can find it by absolute path -- put the staging
    # directory on the runtime search path of everything built here. Must happen
    # before any target is created, which is why it lives at include() time.
    list(APPEND CMAKE_BUILD_RPATH "${CMPH_LIBRARY_DIR}")

    ExternalProject_Add(cmph_upstream
            URL "https://downloads.sourceforge.net/project/cmph/v${CMPH_VERSION}/cmph-${CMPH_VERSION}.tar.gz"
            URL_HASH "SHA256=${CMPH_SHA256}"
            DOWNLOAD_NAME "cmph-${CMPH_VERSION}.tar.gz"
            DOWNLOAD_EXTRACT_TIMESTAMP TRUE
            PREFIX "${CMPH_STAGE_DIR}"
            # cmph is an autotools project from 2018; build in-source rather
            # than relying on its VPATH support.
            BUILD_IN_SOURCE 1
            CONFIGURE_COMMAND <SOURCE_DIR>/configure
                    --prefix=${CMPH_INSTALL_DIR}
                    --disable-static
                    --enable-shared
                    --with-pic
                    --disable-dependency-tracking
            BUILD_COMMAND make
            INSTALL_COMMAND make install
            # Tells Ninja this file appears only after cmph_upstream has run.
            BUILD_BYPRODUCTS "${CMPH_LIBRARY}"
            LOG_DOWNLOAD 1
            LOG_CONFIGURE 1
            LOG_BUILD 1
            LOG_INSTALL 1
            LOG_OUTPUT_ON_FAILURE 1)

    # `make install` does not install CMPH's own license texts, and this mode
    # redistributes the library, so copy them out of the unpacked tarball.
    # All three: COPYING records that cmph is dual licensed LGPL-2 / MPL-1.1
    # and refers to the other two files by name.
    ExternalProject_Add_Step(cmph_upstream licenses
            COMMAND ${CMAKE_COMMAND} -E make_directory
                    ${CMPH_INSTALL_DIR}/share/licenses/cmph
            COMMAND ${CMAKE_COMMAND} -E copy
                    <SOURCE_DIR>/COPYING <SOURCE_DIR>/LGPL-2 <SOURCE_DIR>/MPL-1.1
                    ${CMPH_INSTALL_DIR}/share/licenses/cmph/
            DEPENDEES install
            COMMENT "Staging CMPH license texts")

    if(APPLE)
        # libtool stamps the staging path into the dylib's install name, which
        # would not survive `cmake --install`. Make it rpath-relative so the same
        # binary resolves libcmph from the build tree and from the install prefix.
        ExternalProject_Add_Step(cmph_upstream rpath_id
                COMMAND install_name_tool -id @rpath/libcmph.0.dylib
                        ${CMPH_LIBRARY_DIR}/libcmph.0.dylib
                DEPENDEES install
                COMMENT "Setting @rpath install name on libcmph")
    endif()

    add_library(cmph::cmph SHARED IMPORTED GLOBAL)
    set_target_properties(cmph::cmph PROPERTIES
            IMPORTED_LOCATION "${CMPH_LIBRARY}"
            INTERFACE_INCLUDE_DIRECTORIES "${CMPH_INCLUDE_DIR}")
    add_dependencies(cmph::cmph cmph_upstream)

    # Ship libcmph next to libdiscodb so an installed tree is self-contained.
    # This is the redistribution the licensing note above is about.
    install(DIRECTORY "${CMPH_LIBRARY_DIR}/"
            DESTINATION lib
            FILES_MATCHING
            # Matches the real library and its version symlinks on both
            # platforms: libcmph.so / .so.0 / .so.0.0.0, and libcmph.dylib /
            # libcmph.0.dylib.
            PATTERN "libcmph*${CMAKE_SHARED_LIBRARY_SUFFIX}*")

    # Headers too, so the install prefix can be *built against* and not merely
    # linked at runtime. Without these, setup_linked.py has libcmph but no
    # cmph.h and needs a second prefix pointed at the staging directory.
    install(DIRECTORY "${CMPH_INCLUDE_DIR}/"
            DESTINATION include
            FILES_MATCHING PATTERN "*.h")

    # Ship CMPH's license with the copy of CMPH we are shipping.
    install(DIRECTORY "${CMPH_INSTALL_DIR}/share/licenses/"
            DESTINATION share/licenses)

endif()
