--[[
   LEGACY discodb wrapper for Lua.  require("discodb.legacy")

   Kept unchanged for code written against it. New code should use
   require("discodb") instead, which loads the library itself, iterates
   idiomatically, yields Lua strings rather than raw cdata, reports real
   errors from ddb_error, and supports CNF queries.

   This module resolves symbols through ffi.C, so the CALLER must load
   libdiscodb into the global namespace first AND keep the handle referenced
   for as long as it is used -- see lua/README.md, it is the single easiest
   way to get a segfault here:

     local ddblib = ffi.load("libdiscodb.so", true)   -- keep this alive!
     local discodb = require("discodb.legacy")
     local db = discodb.open("/path/to/ddb")
     local iter = db:keys()
     for i = 1,#iter do
        print(i, iter:next())
     end

   etc.

   TODO:
    - wrap CNF queries
    - discodb construction (currently read-only)
    - report actual errors coming from discodb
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

struct ddb *ddb_new();
int ddb_load(struct ddb *db, int fd);

struct ddb_cursor *ddb_keys(struct ddb *db);
struct ddb_cursor *ddb_values(struct ddb *db);
struct ddb_cursor *ddb_unique_values(struct ddb *db);
struct ddb_cursor *ddb_getitem(struct ddb *db, const struct ddb_entry *key);

void ddb_free(struct ddb *db);
int ddb_error(const struct ddb *db, const char **errstr);
int ddb_free_cursor(struct ddb_cursor *cur);
int ddb_notfound(const struct ddb_cursor *c);

const struct ddb_entry *ddb_next(struct ddb_cursor *cur, int *errcode);
uint64_t ddb_resultset_size(const struct ddb_cursor *cur);
uint64_t ddb_cursor_count(struct ddb_cursor *c, int *err);
]]

local Entry = {
   new = function (str)
      local entry = ffi.new('struct ddb_entry')
      if str then
         entry:store(str)
      end
      return entry
   end,

   __index = {
      store = function (entry, str)
         entry.data = str
         entry.length = #str
         return entry
      end
   },

   __tostring = function (entry)
      -- Defence in depth: next() no longer returns NULL entries, but a NULL
      -- struct ddb_entry * reaching here from anywhere else must not crash.
      if entry == nil then
         return "<null ddb_entry>"
      end
      return ffi.string(entry.data, entry.length)
   end
}

local Cursor = {
   __index = {
      -- Returns nil once the cursor is exhausted. ddb_next() signals the end
      -- by returning NULL, and handing that back as a live cdata pointer makes
      -- the very next tostring() dereference NULL and segfault -- which the
      -- documented `for i = 1,#cur do cur:next() end` loop hides only as long as
      -- the length matches exactly.
      next = function (cursor)
         local err = ffi.new('int[1]')
         local entry = ffi.C.ddb_next(cursor, err)
         if err[0] > 0 then
            error("ddb_next")
         end
         if entry == nil then
            return nil
         end
         return entry
      end,

      size = function (cursor)
         return ffi.C.ddb_resultset_size(cursor)
      end,

      -- NOTE: this consumes the cursor. ddb_cursor_count() counts by iterating
      -- to exhaustion, so next() afterwards yields nothing. Take the count from
      -- a fresh cursor if you still need to read the values.
      count = function (cursor)
         local err = ffi.new('int[1]')
         local count = ffi.C.ddb_cursor_count(cursor, err)
         if err[0] > 0 then
            error("ddb_count")
         end
         return count
      end,

      notfound = function (cursor)
         return ffi.C.ddb_notfound(cursor) ~= 0
      end
   },

   __len = function (cursor)
      return tonumber(cursor:size())
   end
}

local DiscoDB = {
   __index = {
      keys = function (db)
         return ffi.gc(ffi.C.ddb_keys(db), ffi.C.ddb_free_cursor)
      end,

      values = function (db)
         return ffi.gc(ffi.C.ddb_values(db), ffi.C.ddb_free_cursor)
      end,

      unique_values = function (db)
         return ffi.gc(ffi.C.ddb_unique_values(db), ffi.C.ddb_free_cursor)
      end,

      getitem = function (db, k)
         return ffi.gc(ffi.C.ddb_getitem(db, k), ffi.C.ddb_free_cursor)
      end,

      get = function (db, key, default)
         local values = db:getitem(Entry.new(key))
         if values:notfound() then
            return default
         end
         return values
      end
   }
}

ffi.metatype('struct ddb_entry', Entry)
ffi.metatype('struct ddb_cursor', Cursor)
ffi.metatype('struct ddb', DiscoDB)

return {
   open = function (path)
      local file = assert(io.open(path, "r"))
      local fd = ffi.C.fileno(file)
      local db = ffi.gc(ffi.C.ddb_new(), ffi.C.ddb_free)
      if ffi.C.ddb_load(db, fd) > 0 then
         error("ddb_load")
      end
      return db
   end
}
