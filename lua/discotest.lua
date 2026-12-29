--[[
   Test for the modern Lua wrapper, require("discodb").
   Exits non-zero on failure so ctest can run it.

     DISCODB_LIBRARY=/path/to/libdiscodb.so luajit discotest.lua [database.ddb]

   There is no ffi.load here, unlike the legacy test: the module loads the
   library itself and keeps the handle, which is the point of the rewrite.
   Point it at a specific build with DISCODB_LIBRARY (CMake does this); with
   the variable unset the module searches the usual names.

   See discotest_legacy.lua for the same coverage against discodb.legacy.
]]

-- Unbuffered: if a call crashes, the line naming it must already be out.
io.stdout:setvbuf("no")

local dbpath = arg[1] or "/tmp/myths.ddb"

-- Find the modules next to this script, so the test runs from any directory.
local here = arg[0]:match("^(.*)[/\\][^/\\]*$") or "."
package.path = here .. "/?.lua;" .. here .. "/?/init.lua;" .. package.path

local discodb = require("discodb")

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

print(string.format("# library %s", os.getenv("DISCODB_LIBRARY") or "(searched by name)"))
print(string.format("# database %s", dbpath))

local db = assert(discodb.open(dbpath))

--------------------------------------------------------------------------
-- iteration
--------------------------------------------------------------------------

check("keys() iterates strings", function()
   local n = 0
   for key in db:keys() do
      assert(type(key) == "string", "expected a Lua string, got " .. type(key))
      n = n + 1
   end
   assert(n > 0, "no keys")
end)

check("keys() contains Greek and Roman", function()
   local seen = {}
   for key in db:keys() do seen[key] = true end
   assert(seen["Greek"], "key Greek missing")
   assert(seen["Roman"], "key Roman missing")
end)

check("iteration stops on its own", function()
   -- The legacy API needed `for i = 1, #cur`, which walked off the end if the
   -- length was ever wrong. Here exhaustion ends the loop.
   local cur = db:get("Greek")
   local n = 0
   for _ in cur do n = n + 1 end
   assert(n == cur:size(), string.format("iterated %d, size() says %d", n, cur:size()))
   assert(cur:next() == nil, "next() after exhaustion should stay nil")
end)

check("totable()", function()
   local t = db:get("Greek"):totable()
   assert(#t > 0 and type(t[1]) == "string", "expected a list of strings")
end)

--------------------------------------------------------------------------
-- lookup
--------------------------------------------------------------------------

check("get() returns the right values", function()
   local seen = {}
   for v in db:get("Greek") do seen[v] = true end
   assert(seen["Zeus"], "Greek should map to Zeus")
   assert(seen["Hera"], "Greek should map to Hera")
end)

check("get() on a missing key is an empty iterator", function()
   local cur = db:get("no-such-key-exists")
   assert(cur ~= nil, "get() should never return nil")
   local n = 0
   for _ in cur do n = n + 1 end
   assert(n == 0, "expected no values, got " .. n)
end)

check("contains()", function()
   assert(db:contains("Greek") == true, "Greek should be present")
   assert(db:contains("no-such-key-exists") == false, "missing key reported present")
end)

check("count() matches size()", function()
   local expected = db:keys():size()
   assert(db:keys():count() == expected, "count() disagrees with size()")
end)

check("values() and unique_values()", function()
   assert(db:values():size() > 0, "no values")
   assert(db:unique_values():size() > 0, "no unique values")
end)

--------------------------------------------------------------------------
-- CNF queries
--------------------------------------------------------------------------

check("query() single term equals get()", function()
   local a, b = {}, {}
   for v in db:get("Greek") do a[v] = true end
   for v in db:query("Greek") do b[v] = true end
   for k in pairs(a) do assert(b[k], "query() missing " .. k) end
   for k in pairs(b) do assert(a[k], "query() returned extra " .. k) end
end)

check("query() disjunction is a superset", function()
   local greek = db:get("Greek"):totable()
   local both = {}
   for v in db:query("Greek Roman") do both[v] = true end
   for _, v in ipairs(greek) do
      assert(both[v], "OR query dropped " .. v)
   end
end)

check("query() negation excludes", function()
   -- Values of Greek that are not also values of Roman.
   local roman = {}
   for v in db:get("Roman") do roman[v] = true end
   local n = 0
   for v in db:query("Greek & ~Roman") do
      assert(not roman[v], v .. " is a Roman value and should be excluded")
      n = n + 1
   end
   assert(n > 0, "negated query returned nothing at all")
end)

check("query() accepts a structured form", function()
   local from_string, from_table = {}, {}
   for v in db:query("Greek & ~Roman") do from_string[v] = true end
   for v in db:query({ {"Greek"}, {"~Roman"} }) do from_table[v] = true end
   for k in pairs(from_string) do assert(from_table[k], "structured form missing " .. k) end
   for k in pairs(from_table) do assert(from_string[k], "structured form extra " .. k) end
end)

check("query() rejects an empty clause", function()
   local ok = pcall(function() return db:query({ {} }) end)
   assert(not ok, "an empty clause should be an error")
end)

--------------------------------------------------------------------------
-- errors
--------------------------------------------------------------------------

check("open() on a missing file returns nil + message", function()
   local d, err = discodb.open("/nonexistent/nope.ddb")
   assert(d == nil, "expected nil")
   assert(type(err) == "string" and #err > 0, "expected an error message")
end)

print(string.format("# %d failure(s)", failures))
os.exit(failures == 0 and 0 or 1)
