.. _cli:

cli -- Command line tools
====================================================================

The CMake build installs four small programs that wrap the C API. They are
useful on their own and they double as worked examples of the library - each
one is a single file under ``src/util/``.

All of them are built by::

    mkdir cmake-build && cd cmake-build
    cmake -DCMAKE_BUILD_TYPE=Release .. && cmake --build .

The examples below use ``src/tests/animals.txt`` from the repository, whose
first line is a literal ``key value`` pair, so ``key`` shows up as a key of its
own in the output.

ddb_create
----------

Builds a database from a text file of whitespace-separated key/value pairs,
one pair per line::

    $ ddb_create animals.ddb src/tests/animals.txt
    10 key-value pairs read.
    Packing the index..
    Ok! Index written to animals.ddb

Behaviour is controlled by environment variables rather than flags:

``KEYS_ONLY``
    Read one key per line and store it with no values, making the database a
    set.

``UNIQUE_ITEMS``
    Drop duplicate key/value pairs (``DDB_OPT_UNIQUE_ITEMS``). Without it a
    repeated pair marks the database as a multiset, and CNF queries are
    refused.

``DONT_COMPRESS``
    Disable value compression (``DDB_OPT_DISABLE_COMPRESSION``).

ddb_query
---------

Reads a database. The mode is chosen by the second argument::

    $ ddb_query animals.ddb -info
    Total size:              259 bytes
    Items size:              60 bytes
    Values size:             27 bytes
    Number of keys:          4
    Number of items:         10
    Number of unique values: 6
    Key hash:                none
    Compressed?              false
    Hashed?                  false
    Multiset?                false

``Key hash`` names the minimal perfect hash the database was built with, or
``none`` for a database small enough to be scanned linearly (fewer than 25
keys, as here).

``-keys``, ``-values``, ``-uvalues``
    Print all keys, all values, or the unique values.

``-item KEY``
    Print the values of one key::

        $ ddb_query animals.ddb -item mammals
        cow
        dog
        cat
        whale

``-cnf QUERY``
    Evaluate a Boolean query. **Terms separated by spaces are OR-ed together
    inside one clause; the literal token** ``&`` **starts a new clause.** A
    term prefixed with ``~`` is negated. So this is an intersection::

        $ ddb_query animals.ddb -cnf mammals "&" "~pets"
        cow
        whale

    and this, without the ``&``, is a union - a single clause of two terms::

        $ ddb_query animals.ddb -cnf mammals "~pets"
        value
        cow
        dog
        cat
        whale

    Quote ``&`` and ``~`` so the shell does not eat them.

Setting ``VIEW=file`` restricts the results of a ``-cnf`` query to the values
listed in that file, one per line.

ddb_merge
---------

Merges several databases into one, keeping the key/value orientation::

    $ ddb_merge both.ddb animals.ddb myths.ddb
    $ ddb_query both.ddb -keys
    key
    mammals
    pets
    aquatic
    Greek
    ...

The first argument is the output; every argument after it is an input.
``DDB_OPT_UNIQUE_ITEMS`` is always applied, so a pair present in two inputs is
stored once.

ddb_invert
----------

Writes the transpose of a database: every value becomes a key pointing back at
the keys it appeared under::

    $ ddb_invert inverted.ddb animals.ddb
    $ ddb_query inverted.ddb -item cow
    mammals

Choosing the hash algorithm
---------------------------

Every tool that writes a database honours ``DDB_CMPH_ALGO``, which overrides
the built-in default (``bdz``) with ``chd``, ``bmz`` or ``chm``. It is the
easiest way to compare algorithms on your own data without changing any code::

    $ DDB_CMPH_ALGO=chd ddb_create chd.ddb input.txt
    $ ddb_query chd.ddb -info | grep "Key hash"
    Key hash:                chd

An unrecognised name is reported on stderr and ignored. Because the choice is
recorded inside the file, databases built with any algorithm are readable by
any build of discodb.

``DDB_DEBUG_CMPH`` and ``DDB_DEBUG_HUFFMAN`` make the hash builder and the
Huffman coder verbose, which is occasionally useful when a build behaves
unexpectedly.
