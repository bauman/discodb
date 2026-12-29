Lua binding for DiscoDB
=======================

LuaJIT FFI wrapper over `libdiscodb`. **Read-only** — building databases
(`ddb_cons_*`) is not wrapped.

| File | `require` | |
| --- | --- | --- |
| `discodb/init.lua` | `require("discodb")` | current API — use this |
| `discodb/legacy.lua` | `require("discodb.legacy")` | the original wrapper, unchanged |
| `discotest.lua` | | tests the current API (`test20_lua_wrapper`) |
| `discotest_legacy.lua` | | tests the legacy API (`test21_lua_legacy`) |

See `doc/luaapi.rst` for usage examples.

Current API
-----------

```lua
local discodb = require("discodb")              -- loads libdiscodb itself
local db = assert(discodb.open("/path/to.ddb"))

for key   in db:keys()               do print(key) end
for value in db:get("Greek")         do print(value) end
for value in db:query("Greek & ~Roman") do print(value) end

db:contains("Greek")            --> true
db:get("Greek"):totable()       --> { "Zeus", "Hera", ... }
db:keys():size()                --> number of keys
```

Point it at a specific build with `DISCODB_LIBRARY=/path/to/libdiscodb.so`;
otherwise it searches the usual names.

CNF queries take the same syntax as `ddb_query -cnf`, where terms within a
clause are ORed, `&` separates ANDed clauses, and `~` negates:

```lua
db:query("a b & ~c d & e")             -- (a|b) & (!c|d) & (e)
db:query{ {"a","b"}, {"~c","d"}, {"e"} }   -- the same, structured
```

**Queries require a non-multiset database.** `ddb_create` builds a multiset by
default and `ddb_query` refuses to run on one, so the binding raises
`Queries are not supported on multisets`. Build with `UNIQUE_ITEMS=1`:

```bash
UNIQUE_ITEMS=1 ddb_create /tmp/myths.ddb src/tests/mythology.txt
```

(The ctest fixture `tddb_from_kv` always sets `DDB_OPT_UNIQUE_ITEMS`, which is
why the same input yields 208 values there and 211 via a default `ddb_create`.)

### Differences from the legacy API

- the module loads the library and holds the handle, so callers cannot hit the
  `ffi.load` trap described below
- cursors are iterators: `for v in cur do` ends on its own, where the legacy
  `for i = 1, #cur do cur:next() end` walked off the end if the count was wrong
- values are Lua strings, not cdata pointing into library memory
- `get()` on a missing key returns an **empty cursor**, not `nil`, so a loop is
  always safe; use `contains()` when you need the distinction. The legacy
  `get(key, default)` third argument is gone
- errors carry the text `ddb_error()` reports
- **`#cursor` does not work** — use `cur:size()`. LuaJIT ignores `__len` on
  tables unless built with 5.2 compat, so `#cur` would silently be `0` and a
  `for i = 1, #cur` loop would run zero times without erroring

Keep the `ffi.load` handle referenced
-------------------------------------

This applies to `discodb.legacy`, and to any code calling `ffi.load` directly.
The current module does it correctly on your behalf.

**This is the one that will cost you an afternoon.** It looks like a stylistic
detail, it fails intermittently and differently on each platform, and the crash
it produces points nowhere near the cause.

```lua
local ddblib = ffi.load("libdiscodb.so", true)   -- correct: handle retained
ffi.load("libdiscodb.so", true)                  -- WRONG: handle discarded
```

Both lines load the library and both "work" immediately. The difference only
shows up later.

### Why it breaks

`ffi.load` returns a **clib handle**, and that handle owns the library. Discard
it and the handle becomes garbage; when the GC collects it, LuaJIT calls
`dlclose()` and libdiscodb is unloaded — while your database and cursors are
still live.

The damage surfaces on the next call into the library. A cursor stores a
*function pointer* in `c->next`, and `ddb_next()` calls through it:

```c
const struct ddb_entry *ddb_next(struct ddb_cursor *c, int *err)
{
    const struct ddb_entry *e = c->next(c);   /* <-- jumps into unmapped code */
```

After `dlclose`, that pointer refers to an address that is no longer mapped, so
the process dies trying to *fetch the instruction*.

### How to recognise it

The faulting address is the **program counter**, not a data address — frame #0
has no symbol and cannot even be read:

```
stop reason = EXC_BAD_ACCESS (code=1, address=0x1000cb0a4)
    frame #0: 0x00000001000cb0a4
error: memory read failed for 0x1000cb000
```

If a debugger cannot disassemble the frame that crashed, suspect an unloaded
library rather than a bad data pointer. Chasing data lifetimes — which object got
freed, which buffer moved — will waste your time, because nothing was freed.

### Linux is not safe either — it just fails differently

Both platforms genuinely unload the library. Measured on Linux by counting
`libdiscodb` lines in `/proc/self/maps`:

| | after `ffi.load` | after two full GCs |
| --- | --- | --- |
| handle discarded | 4 mappings | **0 mappings** |
| handle retained | 4 mappings | 4 mappings |

What differs is *when* the GC gets to the handle relative to what the program has
already done, which produces three very different outcomes from one bug:

- **Unloaded before any symbol is resolved** → a clean Lua error,
  `undefined symbol: ddb_new`. Observed on Linux.
- **Unloaded after a function pointer is cached** — a cursor's `c->next`, set when
  the cursor was created → segfault on the next `ddb_next`. Observed on macOS,
  typically around iteration 115–120 of 208.
- **Not collected before the program ends** → everything appears to work. Also
  observed on Linux, which is how this hid for so long.

So a passing test proves nothing here. Retain the handle on every platform.

One more measured wrinkle, which is why the segfault is a *macOS* story: on Linux
the unload only takes effect if the library was never actually called into. Use
it first — open a database, create a cursor — then drop the handle and force a
full GC, and `/proc/self/maps` still shows it mapped, so the dangling `c->next`
call keeps working. The attempt to reproduce the macOS crash on Linux therefore
fails, in all three orderings tried. Do not mistake that for safety: Linux simply
relocates the failure to `undefined symbol` at load time instead.

### Symptoms that fit

- Works for small databases, fails on large ones (more iterations, more GC)
- Failure position moves between runs
- `collectgarbage()` makes it reproducible
- `undefined symbol: ddb_*` from a library you know is installed and loaded
- The same loop in C — e.g. `ddb_query mydb -item somekey` — runs clean, proving
  the C library is fine and the problem is in the binding

Other things worth knowing
-------------------------

**`next()` returns `nil` at the end of a cursor.** `ddb_next` signals exhaustion
by returning NULL. Both wrappers convert that to `nil`; do not expect a usable
entry. Earlier versions handed the NULL back as a live pointer, so `tostring()`
on it dereferenced NULL. In the current API you rarely call `next()` directly —
iterate the cursor and it ends by itself.

**`count()` consumes its cursor.** `ddb_cursor_count` counts by iterating to
exhaustion, so `next()` afterwards yields nothing. Use a fresh cursor if you
still need the values:

```lua
local n = db:keys():count()     -- fine, throwaway cursor
local cur = db:keys()
print(cur:count())              -- cur is now exhausted
print(cur:next())               -- nil
```

**`#cursor` is `ddb_resultset_size`,** which for `keys()`, `values()`,
`unique_values()` and `getitem()` is the exact item count, so
`for i = 1, #cur do cur:next() end` lines up. It is still safer to stop on `nil`.

**The `ffi.cdef` block mirrors `src/discodb.h` by hand.** If a `ddb_*` signature
changes there, change it here too — a stale declaration means the FFI call is
made with the wrong ABI and fails in ways no Lua-level error will explain.

Running the test
----------------

ctest picks both up automatically when LuaJIT is installed:

```bash
cmake -S . -B cmake-build && cmake --build cmake-build
ctest --test-dir cmake-build -R "test2[01]" -V
```

Standalone:

```bash
UNIQUE_ITEMS=1 cmake-build/ddb_create /tmp/myths.ddb src/tests/mythology.txt

# current API -- library via the environment, because the module loads it
DISCODB_LIBRARY=cmake-build/libdiscodb.so luajit lua/discotest.lua /tmp/myths.ddb

# legacy API -- library as an argument, because the caller must ffi.load it
luajit lua/discotest_legacy.lua cmake-build/libdiscodb.so /tmp/myths.ddb
```

Arguments are optional and fall back to `libdiscodb.so` and `/tmp/myths.ddb`.
CMake passes explicit paths, so no `LD_LIBRARY_PATH` is needed and macOS picks
up the `.dylib`.
