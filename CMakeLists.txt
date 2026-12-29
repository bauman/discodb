cmake_minimum_required(VERSION 3.23)
project(libdiscodb)

# unclear whether SuperFastHash in ddb_hash.h is fair use within LGPL
# a less restrictive 32bit hash function is now default hash function
# define LGPL_IS_OK to use the original LGPL'd hashing function
#                   undefined uses the less restrictive implementation
# add_definitions(-DLGPL_IS_OK)


##  SECTION 1 -- DEPENDENCIES

option(lgpl-is-ok "use SuperFastHash rather than CityHash" OFF)

INCLUDE_DIRECTORIES(src/)

# Defines the cmph::cmph target linked below. By default CMPH is fetched from
# the upstream project and built from source, because no distro ships it for
# every platform we target; -Duse-system-cmph=ON links an installed libcmph
# instead. cmake/Cmph.cmake explains the licensing difference between the two.
include(${CMAKE_CURRENT_SOURCE_DIR}/cmake/Cmph.cmake)

# When CMPH is bundled it is installed next to libdiscodb, so resolve it
# relative to the consuming binary instead of baking in the staging path.
# Harmless in system mode, where libcmph is found on the normal search path.
if(APPLE)
    set(CMAKE_INSTALL_RPATH "@loader_path;@loader_path/../lib")
else()
    set(CMAKE_INSTALL_RPATH "$ORIGIN;$ORIGIN/../lib")
endif()

if(lgpl-is-ok)
    message("-- requested SuperFastHash with -D lgpl-is-ok, will build with SuperFastHash rather than CityHash")
    add_definitions(-DLGPL_IS_OK)
endif()


set(SOURCE_FILES    src/ddb_delta.c
                    src/ddb_deltalist.c
                    src/ddb_membuffer.c
                    src/ddb_queue.c
                    src/ddb.c
                    src/ddb_cmph.c
                    src/ddb_cnf.c
                    src/ddb_cons.c
                    src/ddb_huffman.c
                    src/ddb_list.c
                    src/ddb_map.c
                    src/ddb_view.c)

set(HEADER_FILES    src/ddb_bits.h
        src/ddb_cmph.h
        src/ddb_delta.h
        src/ddb_deltalist.h
        src/ddb_hash.h
        src/ddb_huffman.h
        src/ddb_internal.h
        src/ddb_list.h
        src/ddb_map.h
        src/ddb_membuffer.h
        src/ddb_profile.h
        src/ddb_queue.h
        src/ddb_types.h
        src/discodb.h
        )


add_library(discodb SHARED ${SOURCE_FILES})

TARGET_LINK_LIBRARIES(discodb cmph::cmph)

#gcc -Wall -O2  -shared -o libdiscodb.so -fPIC  *.c -lcmph



add_executable(ddb_create src/util/create.c)
target_link_libraries(ddb_create discodb )

add_executable(ddb_query src/util/query.c)
target_link_libraries(ddb_query discodb )

add_executable(ddb_merge src/util/merge.c)
target_link_libraries(ddb_merge discodb )

add_executable(ddb_invert src/util/invert.c)
target_link_libraries(ddb_invert discodb )


install(FILES ${HEADER_FILES} DESTINATION include)
install(TARGETS discodb ddb_create ddb_query ddb_merge ddb_invert
        RUNTIME DESTINATION bin
        LIBRARY DESTINATION lib
        ARCHIVE DESTINATION lib/static)

enable_testing()

add_executable(tddb_from_kv src/tests/create_and_query.c)
target_link_libraries(tddb_from_kv discodb )
add_test(NAME test2_ddb_from_kv
        COMMAND tddb_from_kv disco.out ${CMAKE_CURRENT_SOURCE_DIR}/src/tests/input.txt
        WORKING_DIRECTORY ${CMAKE_CURRENT_BINARY_DIR})
set_tests_properties(test2_ddb_from_kv PROPERTIES FIXTURES_SETUP disco_out)


add_executable(tddb_merge src/tests/create_and_merge.c)
target_link_libraries(tddb_merge discodb )
add_test(NAME test3_ddb_from_ddbs
        COMMAND tddb_merge disco_merged.out disco.out
        WORKING_DIRECTORY ${CMAKE_CURRENT_BINARY_DIR})
set_tests_properties(test3_ddb_from_ddbs PROPERTIES FIXTURES_REQUIRED disco_out)


# Build the sample databases the merge/invert tests operate on, straight from the
# text fixtures in src/tests/. Everything lands in the build directory, so no
# pre-existing files in /tmp are required.
add_test(NAME test4_create_animals_ddb
        COMMAND tddb_from_kv animals.ddb ${CMAKE_CURRENT_SOURCE_DIR}/src/tests/animals.txt
        WORKING_DIRECTORY ${CMAKE_CURRENT_BINARY_DIR})
set_tests_properties(test4_create_animals_ddb PROPERTIES FIXTURES_SETUP animals_ddb)

add_test(NAME test5_create_myths_ddb
        COMMAND tddb_from_kv myths.ddb ${CMAKE_CURRENT_SOURCE_DIR}/src/tests/mythology.txt
        WORKING_DIRECTORY ${CMAKE_CURRENT_BINARY_DIR})
set_tests_properties(test5_create_myths_ddb PROPERTIES FIXTURES_SETUP myths_ddb)

add_test(NAME test10_ddbs_from_merge
        COMMAND ddb_merge merged.ddb animals.ddb myths.ddb
        WORKING_DIRECTORY ${CMAKE_CURRENT_BINARY_DIR})
set_tests_properties(test10_ddbs_from_merge PROPERTIES
        FIXTURES_REQUIRED "animals_ddb;myths_ddb"
        FIXTURES_SETUP merged_ddb)

add_test(NAME test11_ddbs_from_merge_inverted
        COMMAND ddb_invert inverted_myths.ddb myths.ddb
        WORKING_DIRECTORY ${CMAKE_CURRENT_BINARY_DIR})
set_tests_properties(test11_ddbs_from_merge_inverted PROPERTIES
        FIXTURES_REQUIRED myths_ddb
        FIXTURES_SETUP inverted_ddb)


# ddb_merge/ddb_invert above only report that they exited cleanly; these read the
# databases they wrote back off disk and check the keys resolve to the right values.
add_executable(tddb_verify src/tests/verify_ddb.c)
target_link_libraries(tddb_verify discodb )

add_test(NAME test10a_inspect_merged_animals
        COMMAND tddb_verify merged.ddb mammals cow dog cat whale
        WORKING_DIRECTORY ${CMAKE_CURRENT_BINARY_DIR})
set_tests_properties(test10a_inspect_merged_animals PROPERTIES FIXTURES_REQUIRED merged_ddb)

add_test(NAME test10b_inspect_merged_myths
        COMMAND tddb_verify merged.ddb Greek Aphrodite Apollo Zeus
        WORKING_DIRECTORY ${CMAKE_CURRENT_BINARY_DIR})
set_tests_properties(test10b_inspect_merged_myths PROPERTIES FIXTURES_REQUIRED merged_ddb)

add_test(NAME test11a_inspect_inverted
        COMMAND tddb_verify inverted_myths.ddb Aphrodite Greek
        WORKING_DIRECTORY ${CMAKE_CURRENT_BINARY_DIR})
set_tests_properties(test11a_inspect_inverted PROPERTIES FIXTURES_REQUIRED inverted_ddb)


# The Lua wrappers bind libdiscodb through LuaJIT's FFI, so they need a real
# luajit to exercise. Optional: no luajit, no tests, rather than a configure
# error -- Lua is not part of the primary Python workflow.
#
# Both are pointed at this build's library explicitly rather than relying on
# LD_LIBRARY_PATH, which also makes them work on macOS where it is a .dylib.
# They differ in how: the modern module loads the library itself and reads
# DISCODB_LIBRARY, while the legacy module requires the caller to ffi.load it
# and so takes the path as an argument.
find_program(LUAJIT_EXECUTABLE luajit)
if(LUAJIT_EXECUTABLE)
    message(STATUS "LuaJIT: ${LUAJIT_EXECUTABLE} -- Lua wrapper tests enabled")

    add_test(NAME test20_lua_wrapper
            COMMAND ${LUAJIT_EXECUTABLE}
                    ${CMAKE_CURRENT_SOURCE_DIR}/lua/discotest.lua
                    myths.ddb
            WORKING_DIRECTORY ${CMAKE_CURRENT_BINARY_DIR})
    set_tests_properties(test20_lua_wrapper PROPERTIES
            FIXTURES_REQUIRED myths_ddb
            ENVIRONMENT "DISCODB_LIBRARY=$<TARGET_FILE:discodb>")

    add_test(NAME test21_lua_legacy
            COMMAND ${LUAJIT_EXECUTABLE}
                    ${CMAKE_CURRENT_SOURCE_DIR}/lua/discotest_legacy.lua
                    $<TARGET_FILE:discodb>
                    myths.ddb
            WORKING_DIRECTORY ${CMAKE_CURRENT_BINARY_DIR})
    set_tests_properties(test21_lua_legacy PROPERTIES FIXTURES_REQUIRED myths_ddb)
else()
    message(STATUS "LuaJIT not found -- skipping the Lua wrapper tests")
endif()


