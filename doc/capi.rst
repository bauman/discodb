.. capi:

capi -- C library to read/write DiscoDBs
====================================================================

The C library is the native interface for reading and writing DiscoDBs; the
Python and Lua bindings and the :ref:`command line tools <cli>` are all thin
wrappers over it. The whole public API is ``src/discodb.h``.

Link against both discodb and cmph:

.. code-block:: bash

    cc myprogram.c -ldiscodb -lcmph

Every snippet on this page comes from a single program that is compiled with
``-Wall -Wextra`` and run; the outputs shown are the ones it produces.

Building a database
-------------------

Add key/value pairs to a ``ddb_cons``, then serialize it with
``ddb_cons_finalize``. Entries are copied into the constructor during
``ddb_cons_add``, so the memory you built them from can be reused or freed
immediately afterwards.

.. code-block:: c

    struct ddb_cons *cons;
    char *data;
    uint64_t size;
    uint64_t flags = DDB_OPT_UNIQUE_ITEMS;
    const char *pairs[][2] = {{"mammals", "cow"}, {"mammals", "whale"},
                              {"pets", "cow"}, {"pets", "cat"}};
    int i;

    if (!(cons = ddb_cons_new())){
        fprintf(stderr, "Couldn't initialize constructor: out of memory\n");
        exit(1);
    }
    for (i = 0; i < 4; i++){
        struct ddb_entry key = {.data = pairs[i][0],
                                .length = strlen(pairs[i][0])};
        struct ddb_entry val = {.data = pairs[i][1],
                                .length = strlen(pairs[i][1])};
        if (ddb_cons_add(cons, &key, &val)){
            fprintf(stderr, "Adding '%s':'%s' failed\n",
                    pairs[i][0], pairs[i][1]);
            exit(1);
        }
    }
    if (!(data = ddb_cons_finalize(cons, &size, flags))){
        fprintf(stderr, "Packing the index failed\n");
        exit(1);
    }
    ddb_cons_free(cons);

``ddb_cons_finalize`` returns a flat buffer of ``size`` bytes that **the caller
owns and must** ``free()``. Writing it out is an ordinary ``fwrite``; there is
no separate serialization step, because the buffer already *is* the file
format.

Passing ``NULL`` as the value to ``ddb_cons_add`` adds a key with no values,
which is how a DiscoDB becomes a set.

Finalize flags
~~~~~~~~~~~~~~

``flags`` is a bit field:

``DDB_OPT_UNIQUE_ITEMS``
    Drop duplicate key/value pairs. Without it, a repeated pair marks the
    database as a multiset and ``ddb_query`` refuses to run on it with
    ``DDB_ERR_QUERY_NOT_SUPPORTED``.

``DDB_OPT_DISABLE_COMPRESSION``
    Skip Huffman compression of values. DiscoDB also disables it on its own
    when the values are too few or too short to benefit.

``DDB_OPT_HASH_BDZ``, ``DDB_OPT_HASH_CHD``, ``DDB_OPT_HASH_BMZ``, ``DDB_OPT_HASH_CHM``
    Which CMPH minimal perfect hash indexes the keys. Leaving these bits unset
    (``DDB_OPT_HASH_DEFAULT``) selects the algorithm that measures smallest and
    fastest, currently ``bdz``. The environment variable ``DDB_CMPH_ALGO``
    overrides whatever the caller asked for, which makes it easy to compare
    algorithms without rebuilding. ``ddb_hash_algo_flag()`` converts a name to
    its flag.

    Only minimal algorithms can be offered: CMPH's ``*_PH`` variants return ids
    beyond the key count, which the on-disk key ordering cannot represent.

Opening a database
------------------

``ddb_load`` memory-maps a file descriptor; ``ddb_loads`` adopts a buffer you
already have (from ``ddb_cons_finalize``, a network read, ...) without copying
it, in which case the buffer must outlive the ``struct ddb``.

.. code-block:: c

    static struct ddb *open_discodb(const char *file)
    {
        struct ddb *db;
        int fd;

        if (!(db = ddb_new())){
            fprintf(stderr, "Couldn't initialize discodb: Out of memory\n");
            exit(1);
        }
        if ((fd = open(file, O_RDONLY)) == -1){
            fprintf(stderr, "Couldn't open discodb %s\n", file);
            exit(1);
        }
        if (ddb_load(db, fd)){
            const char *err;
            ddb_error(db, &err);
            fprintf(stderr, "Invalid discodb in %s: %s\n", file, err);
            exit(1);
        }
        close(fd);
        return db;
    }

The descriptor may be closed once the mapping exists. ``ddb_error`` turns the
database's error state into a human-readable string.

Cursors
-------

Every read returns a ``ddb_cursor``: ``ddb_getitem`` for the values of one key,
``ddb_keys`` / ``ddb_values`` / ``ddb_unique_values`` for whole-database
iteration, and ``ddb_query`` for Boolean queries. Iterate with ``ddb_next``
until it returns ``NULL``, then free the cursor exactly once.

.. code-block:: c

    struct ddb_entry e = {.data = key, .length = strlen(key)};
    struct ddb_cursor *cur;
    const struct ddb_entry *value;
    int err = 0;

    if (!(cur = ddb_getitem(db, &e))){
        const char *msg;
        ddb_error(db, &msg);
        fprintf(stderr, "Lookup failed: %s\n", msg);
        exit(1);
    }
    if (ddb_notfound(cur))
        printf("'%s' not found\n", key);
    else
        while ((value = ddb_next(cur, &err)))
            printf("%s -> %.*s\n", key, value->length, value->data);
    if (err){
        fprintf(stderr, "Iteration failed: out of memory\n");
        exit(1);
    }
    ddb_free_cursor(cur);

Two things worth noting:

- A missing key is **not** an error. ``ddb_getitem`` still returns a cursor;
  ``ddb_notfound`` tells you it is empty. ``NULL`` means allocation failure.
- ``ddb_next`` reports errors through its ``int *`` argument, and a
  decompression failure ends iteration early, so check it after the loop rather
  than trusting the ``NULL``.

The ``ddb_entry`` handed back by ``ddb_next`` is owned by the cursor and is
only valid until the next call. Copy it if you need to keep it.
``ddb_resultset_size`` gives the size of a result without iterating;
``ddb_cursor_count`` counts it by iterating, without decompressing values.

Queries
-------

``ddb_query`` evaluates Conjunctive Normal Form: an array of clauses, each an
array of terms, where terms inside a clause are OR-ed and the clauses are
AND-ed. ``nnot`` negates a term. The query below is ``mammals & ~pets``:

.. code-block:: c

    struct ddb_query_term mammals = {.key = {.data = "mammals", .length = 7},
                                     .nnot = 0};
    struct ddb_query_term not_pets = {.key = {.data = "pets", .length = 4},
                                      .nnot = 1};
    struct ddb_query_clause clauses[2] = {{.terms = &mammals, .num_terms = 1},
                                          {.terms = &not_pets, .num_terms = 1}};
    struct ddb_cursor *cur;
    const struct ddb_entry *value;
    int err = 0;

    if (!(cur = ddb_query(db, clauses, 2))){
        const char *msg;
        ddb_error(db, &msg);
        fprintf(stderr, "Query failed: %s\n", msg);
        exit(1);
    }
    while ((value = ddb_next(cur, &err)))
        printf("query -> %.*s\n", value->length, value->data);
    ddb_free_cursor(cur);

Output::

    query -> whale

Views
-----

A view is a set of values that query results are intersected with. It is
resolved to value ids once, when it is finalized, so reusing one view across
many queries is cheaper than filtering results afterwards.

.. code-block:: c

    struct ddb_view_cons *cons;
    struct ddb_view *view;
    struct ddb_entry only = {.data = "cow", .length = 3};

    if (!(cons = ddb_view_cons_new()))
        exit(1);
    if (ddb_view_cons_add(cons, &only))
        exit(1);
    if (!(view = ddb_view_cons_finalize(cons, db)))
        exit(1);
    ddb_view_cons_free(cons);

    printf("view holds %u values\n", ddb_view_size(view));
    if (!(cur = ddb_query_view(db, &clause, 1, view)))
        exit(1);
    while ((value = ddb_next(cur, &err)))
        printf("view  -> %.*s\n", value->length, value->data);
    ddb_free_cursor(cur);
    ddb_view_free(view);

With a view holding only ``cow``, a query for ``mammals`` (``cow`` and
``whale``) yields::

    view holds 1 values
    view  -> cow

The view constructor can be freed as soon as the view exists, but the view
itself must outlive every query that uses it.

Inspecting a database
---------------------

``ddb_features`` fills a ``ddb_features_t`` with counts and sizes, and
``ddb_hash_algo_name`` reports which hash the key index was built with, or
``"none"`` for a database below ``DDB_HASH_MIN_KEYS`` (25) keys, which is
scanned linearly.

.. code-block:: c

    ddb_features_t features;
    ddb_features(db, features);
    printf("%llu keys, %llu values, hash '%s'\n",
           (long long unsigned)features[DDB_NUM_KEYS],
           (long long unsigned)features[DDB_NUM_VALUES],
           ddb_hash_algo_name(db));

Output for the database built above::

    2 keys, 4 values, hash 'none'

Who frees what
--------------

============================================  ==========================================
Obtained from                                 Released with
============================================  ==========================================
``ddb_cons_new``                              ``ddb_cons_free``
``ddb_cons_finalize`` (the buffer)            ``free``
``ddb_new`` / ``ddb_load`` / ``ddb_loads``    ``ddb_free`` (unmaps if it was mapped)
``ddb_dumps`` (the buffer)                    ``free``
any ``ddb_cursor``                            ``ddb_free_cursor``
``ddb_view_cons_new``                         ``ddb_view_cons_free``
``ddb_view_cons_finalize``                    ``ddb_view_free``
============================================  ==========================================

``struct ddb_entry`` values returned by cursors are borrowed, never freed by
the caller. A ``ddb`` created with ``ddb_loads`` does not own its buffer, so
free the buffer yourself after ``ddb_free``.
