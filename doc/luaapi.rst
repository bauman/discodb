
.. luaapi:

luaapi -- Lua library to read/write DiscoDBs
====================================================================

A LuaJIT FFI binding that links against ``libdiscodb`` at runtime.

This api is currently **read only** -- building databases (``ddb_cons_*``) is
not wrapped.

The examples below use a database built from the mythology fixture in the
repository, so there is nothing to download:

.. code-block:: bash

    UNIQUE_ITEMS=1 ddb_create /tmp/myths.ddb src/tests/mythology.txt

``UNIQUE_ITEMS=1`` matters for the query examples further down: without it
``ddb_create`` builds a *multiset*, which keeps duplicate values, and
``ddb_query`` refuses to run against one -- the binding reports
``Queries are not supported on multisets``. Plain key lookup works either way.

The module loads ``libdiscodb`` itself. If it is not on the loader's search
path, name it explicitly:

.. code-block:: bash

    export DISCODB_LIBRARY=/path/to/libdiscodb.so


Open and list keys
------------------

.. code-block:: lua

    local discodb = require("discodb")
    local db = assert(discodb.open("/tmp/myths.ddb"))

    for key in db:keys() do
        print(key)
    end

Keys and values arrive as ordinary Lua strings. Cursors are iterators, so a
loop ends on its own; there is no length to get wrong.


Look up a key
-------------

.. code-block:: lua

    local discodb = require("discodb")
    local db = assert(discodb.open("/tmp/myths.ddb"))

    for value in db:get("Greek") do
        print(value)
    end

``get()`` always returns a cursor. For a key that is not present the cursor is
simply empty, so the loop above is safe either way -- a key in a DiscoDB always
has at least one value, so "empty" and "missing" mean the same thing.


Check whether a key exists
--------------------------

When the distinction matters for control flow, ask directly:

.. code-block:: lua

    local discodb = require("discodb")
    local db = assert(discodb.open("/tmp/myths.ddb"))

    if db:contains("Major") then
        print("present")
    else
        print("key does not exist")
    end


Collecting results
------------------

.. code-block:: lua

    local values = db:get("Greek"):totable()   --> { "Zeus", "Hera", ... }
    local nkeys  = db:keys():size()            --> number of keys

Use ``size()``, not ``#cursor``: LuaJIT ignores ``__len`` on tables unless it
was built with 5.2 compatibility, so ``#cursor`` would quietly evaluate to
zero rather than raising an error.

``count()`` also reports a size, but it counts by iterating to exhaustion --
the underlying ``ddb_cursor_count`` does -- so the cursor is spent afterwards.
Take it from a throwaway cursor unless you no longer need the values.


Boolean (CNF) queries
---------------------

Queries take the same syntax as ``ddb_query -cnf``: terms separated by spaces
are ORed, ``&`` separates ANDed clauses, and ``~`` negates a term.

The database must not be a multiset -- see ``UNIQUE_ITEMS=1`` above.

.. code-block:: lua

    local discodb = require("discodb")
    local db = assert(discodb.open("/tmp/myths.ddb"))

    -- values of Greek that are not also values of Roman
    for value in db:query("Greek & ~Roman") do
        print(value)
    end

The equivalent structured form avoids quoting issues and is easier to build
programmatically:

.. code-block:: lua

    db:query{ {"Greek"}, {"~Roman"} }

    -- (a or b) and (not c or d) and (e)
    db:query{ {"a", "b"}, {"~c", "d"}, {"e"} }


Errors
------

``open()`` returns ``nil`` plus a message rather than raising, so it composes
with ``assert``:

.. code-block:: lua

    local db, err = discodb.open("/no/such/file.ddb")
    if not db then
        print(err)
    end

Failures from the library itself carry the text ``ddb_error()`` reports.


The legacy binding
------------------

The original wrapper is still available, unchanged, as ``discodb.legacy``. It
differs in several ways that make it easy to misuse, and new code should prefer
``require("discodb")``:

.. code-block:: lua

    local ffi = require("ffi")
    local ddblib = ffi.load("libdiscodb.so", true)   -- MUST stay referenced
    local discodb = require("discodb.legacy")
    local db = discodb.open("/tmp/myths.ddb")
    local iter = db:get("Roman")
    if iter then
        for i = 1, #iter do
            print(i, iter:next())
        end
    end

Note that the caller has to load the library *and keep the handle alive* for as
long as it is used. Dropping it lets the garbage collector unload the library
out from under live cursors; see ``lua/README.md`` for what that looks like.
The current binding removes that hazard by loading the library itself.
