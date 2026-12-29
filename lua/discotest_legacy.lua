--[[
   Test for the LEGACY Lua wrapper (discodb.legacy). Exits non-zero on failure, so ctest can run it.

     luajit discotest.lua [libdiscodb] [database.ddb]

   Both arguments are optional and default to the values that worked before this
   was a real test, so the old invocation still behaves as documented:

     LD_LIBRARY_PATH=... luajit discotest.lua      # libdiscodb.so, /tmp/myths.ddb

   CMake passes explicit paths instead (see add_test in CMakeLists.txt), which
   avoids LD_LIBRARY_PATH entirely and works on macOS where the library is a
   .dylib. The database is expected to be built from src/tests/mythology.txt.
]]

-- Unbuffered: if a call segfaults, the line naming it must already be out,
-- otherwise the crash takes the diagnosis with it.
io.stdout:setvbuf("no")

local ffi = require("ffi")

local libpath = arg[1] or "libdiscodb.so"
local dbpath = arg[2] or "/tmp/myths.ddb"

-- Find the modules next to this script, so the test runs from any directory.
local here = arg[0]:match("^(.*)[/\\][^/\\]*$") or "."
package.path = here .. "/?.lua;" .. here .. "/?/init.lua;" .. package.path

-- MUST stay referenced for the lifetime of the script. ffi.load returns a clib
-- handle; drop it and the GC dlclose()s libdiscodb, after which a cursor's
-- c->next function pointer refers to unmapped code and ddb_next jumps into
-- nothing. On macOS that is a reliable EXC_BAD_ACCESS partway through a long
-- iteration; Linux happens to survive it.
local ddblib = ffi.load(libpath, true)  -- global namespace: discodb.legacy uses ffi.C
assert(ddblib, "failed to load " .. libpath)
local discodb = require("discodb.legacy")

local failures = 0

local function check(label, fn)
   local ok, err = pcall(fn)
   if ok then
      print(string.format("ok       %s", label))
   else
      failures = failures + 1
      print(string.format("FAIL     %s: %s", label, tostring(err)))
   end
end

print(string.format("# library %s", libpath))
print(string.format("# database %s", dbpath))

local db = discodb.open(dbpath)

check("keys() is non-empty", function()
   local n = #db:keys()
   assert(n > 0, "no keys in database")
end)

check("keys() contains Greek and Roman", function()
   local seen = {}
   local cur = db:keys()
   for _ = 1, #cur do
      seen[tostring(cur:next())] = true
   end
   assert(seen["Greek"], "key Greek missing")
   assert(seen["Roman"], "key Roman missing")
end)

check("get() returns values for a known key", function()
   local cur = db:get("Greek")
   assert(cur ~= nil, "nil cursor for an existing key")
   local seen = {}
   for _ = 1, #cur do
      seen[tostring(cur:next())] = true
   end
   assert(seen["Zeus"], "Greek should map to Zeus")
   assert(seen["Hera"], "Greek should map to Hera")
end)

check("get() on a missing key returns nil", function()
   assert(db:get("no-such-key-exists") == nil, "expected nil")
end)

check("get() honours the default argument", function()
   local v = db:get("no-such-key-exists", "fallback")
   assert(v == "fallback", "expected the default to be returned")
end)

check("notfound() is false for a hit", function()
   assert(db:get("Greek"):notfound() == false, "existing key reported notfound")
end)

-- Regression: next() used to hand back the NULL that ddb_next returns at the
-- end of a cursor, so tostring() on it dereferenced NULL and segfaulted.
check("next() past the end returns nil", function()
   local cur = db:get("Greek")
   for _ = 1, #cur do cur:next() end
   local past = cur:next()
   assert(past == nil, "expected nil past the end, got " .. tostring(past))
   -- tostring() on the result must also be safe, not a crash.
   assert(tostring(past) == "nil")
end)

-- Regression: count() passed one argument to ddb_cursor_count(c, err), which
-- always raised "wrong number of arguments for function call".
check("count() matches the key count", function()
   local expected = #db:keys()
   local counted = tonumber(db:keys():count())
   assert(counted == expected,
          string.format("count() gave %d, expected %d", counted, expected))
end)

-- Documented consequence of ddb_cursor_count iterating to exhaustion.
check("count() consumes its cursor", function()
   local cur = db:keys()
   cur:count()
   assert(cur:next() == nil, "cursor should be exhausted after count()")
end)

check("values() and unique_values() open", function()
   assert(#db:values() > 0, "no values")
   assert(#db:unique_values() > 0, "no unique values")
end)

print(string.format("# %d failure(s)", failures))
os.exit(failures == 0 and 0 or 1)
