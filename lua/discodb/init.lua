--[[
   DiscoDB wrapper for Lua (LuaJIT FFI).  require("discodb")

     local discodb = require("discodb")
     local db = assert(discodb.open("/path/to/db.ddb"))

     for key in db:keys() do print(key) end
     local n = db:keys():size()          -- note: size(), not #cursor
     for value in db:get("Greek") do print(value) end
     for value in db:query("Greek & ~Roman") do print(value) end

   Differences from require("discodb.legacy"), which this replaces:

     * the library is loaded here, once, and the handle is held for the
       lifetime of the module. Callers no longer have to ffi.load() first,
       which removes the easiest way to crash this binding -- see
       lua/README.md.
     * iterators instead of index loops, so walking off the end is not
       possible. Legacy `for i = 1, #cur do cur:next() end` had no guard.
     * values arrive as Lua strings, not cdata pointing into library memory,
       so nothing dangles once a cursor is collected.
     * errors carry the message ddb_error() reports, not a bare function name.
     * CNF queries are supported.

   Still read-only: building databases (ddb_cons_*) is not wrapped.
]]

local ffi = require("ffi")

ffi.cdef[[
int fileno(void *FILE);

struct ddb;
struct ddb_cursor;
struct ddb_entry {
    const char *data;
    uint32_t length;
};
struct ddb_query_term {
    struct ddb_entry key;
    int nnot;
};
struct ddb_query_clause {
    struct ddb_query_term *terms;
    uint32_t num_terms;
};

struct ddb *ddb_new(void);
int ddb_load(struct ddb *db, int fd);
void ddb_free(struct ddb *db);
int ddb_error(const struct ddb *db, const char **errstr);

struct ddb_cursor *ddb_keys(struct ddb *db);
struct ddb_cursor *ddb_values(struct ddb *db);
struct ddb_cursor *ddb_unique_values(struct ddb *db);
struct ddb_cursor *ddb_getitem(struct ddb *db, const struct ddb_entry *key);
struct ddb_cursor *ddb_query(struct ddb *db,
    const struct ddb_query_clause *clauses, uint32_t num_clauses);

int ddb_free_cursor(struct ddb_cursor *cur);
int ddb_notfound(const struct ddb_cursor *c);
const struct ddb_entry *ddb_next(struct ddb_cursor *cur, int *errcode);
uint64_t ddb_resultset_size(const struct ddb_cursor *cur);
uint64_t ddb_cursor_count(struct ddb_cursor *c, int *err);
]]

-- Load libdiscodb once and KEEP THE HANDLE for the lifetime of this module.
-- Dropping it lets the GC dlclose() the library while databases and cursors
-- are still live; see lua/README.md for what that looks like when it bites.
local lib
local tried = {}
do
   local candidates = {}
   if os.getenv("DISCODB_LIBRARY") then
      candidates[#candidates + 1] = os.getenv("DISCODB_LIBRARY")
   end
   -- "discodb" lets LuaJIT apply the platform's own prefix/suffix.
   candidates[#candidates + 1] = "discodb"
   candidates[#candidates + 1] = "libdiscodb.so"
   candidates[#candidates + 1] = "libdiscodb.dylib"

   for _, name in ipairs(candidates) do
      local ok, handle = pcall(ffi.load, name)
      if ok then
         lib = handle
         break
      end
      tried[#tried + 1] = name
   end
   if not lib then
      error("discodb: could not load libdiscodb (tried: " ..
            table.concat(tried, ", ") ..
            "). Set DISCODB_LIBRARY to an explicit path.", 2)
   end
end

local M = { _lib = lib }   -- _lib is also a second, explicit anchor

--------------------------------------------------------------------------
-- internals
--------------------------------------------------------------------------

-- Copy a Lua string into FFI-owned memory and point an entry at it. Assigning
-- a Lua string straight to entry.data borrows the string's bytes, which is
-- only valid while that exact string stays referenced -- too subtle to rely on
-- when the entry outlives the expression that made it.
local function entry_from(buf_list, str)
   local n = #str
   local buf = ffi.new("char[?]", n)
   ffi.copy(buf, str, n)
   buf_list[#buf_list + 1] = buf          -- anchor until the C call returns
   return buf, n
end

local function db_error(db, fallback)
   local errstr = ffi.new("const char *[1]")
   local code = lib.ddb_error(db, errstr)
   if errstr[0] ~= nil then
      return string.format("%s (ddb error %d)", ffi.string(errstr[0]), code)
   end
   return fallback
end

-- Wraps a cursor as something you can both iterate and measure:
--     for v in cur do ... end
--     cur:size(), cur:count(), cur:totable()
local Cursor = {}
Cursor.__index = Cursor

function Cursor.new(ptr, db)
   if ptr == nil then
      return nil
   end
   -- The closure captures db, so a live cursor keeps its database alive.
   -- ddb_free(db) munmaps, and every cursor holds c->db.
   local self = setmetatable({
      _ptr = ffi.gc(ptr, function (c)
         local _ = db
         lib.ddb_free_cursor(c)
      end),
      _db = db,
      _done = false,
   }, Cursor)
   return self
end

-- One step. Returns a Lua string, or nil at the end.
function Cursor:next()
   if self._done then
      return nil
   end
   local err = ffi.new("int[1]")
   local e = lib.ddb_next(self._ptr, err)
   if err[0] > 0 then
      error("discodb: " .. db_error(self._db, "ddb_next failed"), 2)
   end
   if e == nil then
      self._done = true
      return nil
   end
   return ffi.string(e.data, e.length)
end

-- Deliberately NOT exposed as __len: LuaJIT ignores __len on tables unless
-- built with 5.2 compat, so `#cur` would quietly evaluate to 0 and a
-- `for i = 1, #cur` loop would run zero times with no error at all. Iterate
-- the cursor instead; use size() when you genuinely need the number.
function Cursor:size()
   return tonumber(lib.ddb_resultset_size(self._ptr))
end

-- Counts by iterating to exhaustion, which is what ddb_cursor_count does, so
-- the cursor is spent afterwards. Marked done so next() stays honest.
function Cursor:count()
   local err = ffi.new("int[1]")
   local n = lib.ddb_cursor_count(self._ptr, err)
   if err[0] > 0 then
      error("discodb: " .. db_error(self._db, "ddb_cursor_count failed"), 2)
   end
   self._done = true
   return tonumber(n)
end

function Cursor:notfound()
   return lib.ddb_notfound(self._ptr) ~= 0
end

function Cursor:totable()
   local out = {}
   for v in self do
      out[#out + 1] = v
   end
   return out
end

-- Makes `for v in cursor do` work: the generic for calls the cursor itself.
function Cursor:__call()
   return self:next()
end

--------------------------------------------------------------------------
-- CNF parsing
--------------------------------------------------------------------------

-- Accepts the same syntax as `ddb_query -cnf`:
--     "a b & ~c d & e"  ==  (a OR b) AND ((NOT c) OR d) AND (e)
-- or the structured equivalent:
--     { {"a", "b"}, {"~c", "d"}, {"e"} }
local function parse_cnf(q)
   if type(q) == "table" then
      return q
   end
   local clauses, current = {}, {}
   for token in tostring(q):gmatch("%S+") do
      if token == "&" then
         clauses[#clauses + 1] = current
         current = {}
      else
         current[#current + 1] = token
      end
   end
   clauses[#clauses + 1] = current
   return clauses
end

--------------------------------------------------------------------------
-- database
--------------------------------------------------------------------------

local DiscoDB = {}
DiscoDB.__index = DiscoDB

function DiscoDB:keys()
   return Cursor.new(lib.ddb_keys(self._ptr), self._ptr)
end

function DiscoDB:values()
   return Cursor.new(lib.ddb_values(self._ptr), self._ptr)
end

function DiscoDB:unique_values()
   return Cursor.new(lib.ddb_unique_values(self._ptr), self._ptr)
end

-- Always returns an iterable cursor; it is simply empty when the key is
-- absent. A key in a DiscoDB always has at least one value, so "empty" and
-- "missing" mean the same thing and callers need no nil check to loop.
-- Use :contains() when the distinction matters for control flow.
function DiscoDB:get(key)
   local anchor = {}
   local data, len = entry_from(anchor, key)
   local e = ffi.new("struct ddb_entry")
   e.data, e.length = data, len
   local cur = Cursor.new(lib.ddb_getitem(self._ptr, e), self._ptr)
   if cur == nil then
      error("discodb: " .. db_error(self._ptr, "ddb_getitem failed"), 2)
   end
   return cur
end

function DiscoDB:contains(key)
   return not self:get(key):notfound()
end

-- CNF query. See parse_cnf for the accepted forms.
function DiscoDB:query(q)
   local parsed = parse_cnf(q)
   local anchor = {}                      -- keeps every key buffer alive

   local nclauses = #parsed
   if nclauses == 0 then
      error("discodb: empty query", 2)
   end

   local clauses = ffi.new("struct ddb_query_clause[?]", nclauses)
   local term_arrays = {}                 -- anchored for the same reason

   for i, clause in ipairs(parsed) do
      local nterms = #clause
      if nterms == 0 then
         error("discodb: query clause " .. i .. " has no terms", 2)
      end
      local terms = ffi.new("struct ddb_query_term[?]", nterms)
      term_arrays[#term_arrays + 1] = terms
      for j, token in ipairs(clause) do
         local negated = token:sub(1, 1) == "~"
         local word = negated and token:sub(2) or token
         local data, len = entry_from(anchor, word)
         terms[j - 1].key.data = data
         terms[j - 1].key.length = len
         terms[j - 1].nnot = negated and 1 or 0
      end
      clauses[i - 1].terms = terms
      clauses[i - 1].num_terms = nterms
   end

   local cur = Cursor.new(lib.ddb_query(self._ptr, clauses, nclauses), self._ptr)
   if cur == nil then
      error("discodb: " .. db_error(self._ptr, "ddb_query failed"), 2)
   end
   return cur
end

--------------------------------------------------------------------------
-- module
--------------------------------------------------------------------------

-- Returns a database, or nil plus a message. The file handle only has to
-- survive ddb_load: it mmaps, and the mapping outlives the descriptor.
function M.open(path)
   local file, ferr = io.open(path, "r")
   if not file then
      return nil, ferr
   end

   local fd = ffi.C.fileno(file)
   local ptr = lib.ddb_new()
   if ptr == nil then
      file:close()
      return nil, "discodb: ddb_new failed (out of memory?)"
   end
   ptr = ffi.gc(ptr, lib.ddb_free)

   if lib.ddb_load(ptr, fd) ~= 0 then
      local msg = db_error(ptr, "ddb_load failed")
      file:close()
      return nil, "discodb: " .. msg .. " (" .. path .. ")"
   end
   file:close()

   return setmetatable({ _ptr = ptr }, DiscoDB)
end

M.Cursor = Cursor

return M
