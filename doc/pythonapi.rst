.. pythonapi:

pythonapi -- Python library to read/write DiscoDBs
====================================================================

The Python package is published to PyPI as **pydiscodb** (the ``discodb`` name
was taken); the module you import is still ``discodb``.

.. code-block:: bash

    pip install pydiscodb

The wheel compiles the C sources directly into the ``discodb._discodb``
extension, so the only external requirement at runtime is **libcmph**
(see :ref:`installing <discodb>`). A second build mode,
``setup_linked.py``, links against a system-wide ``libdiscodb`` instead; use it
only when you have deliberately installed the C library.

**Keys and values are bytes.** Passing :class:`str` raises ``TypeError``. A
value may be given as a single ``bytes`` object or as any iterable of them, so
``{b'k': b'v'}`` and ``{b'k': [b'v']}`` build the same database.

Every example on this page runs when the docs are built (``make doctest``),
in a scratch directory.

.. testsetup:: pythonapi

    import os, tempfile
    os.chdir(tempfile.mkdtemp())

Building a DiscoDB
------------------

The quickest way is to hand the constructor a mapping:

.. doctest:: pythonapi

    >>> from discodb import DiscoDB, Q
    >>> animals = DiscoDB({b'mammals': [b'cow', b'dog', b'cat', b'whale'],
    ...                    b'pets': [b'dog', b'cat', b'goldfish'],
    ...                    b'aquatic': [b'goldfish', b'whale']})
    >>> sorted(animals[b'pets'])
    [b'cat', b'dog', b'goldfish']

Incrementally adding key/value pairs to a constructor
-----------------------------------------------------

To build a discodb from a stream, start a
:class:`discodb.DiscoDBConstructor` and add key/value pairs one at a time.
Keys and/or values may be duplicated, DiscoDB will take care of it.

.. doctest:: pythonapi

    >>> import discodb
    >>> a = discodb.DiscoDBConstructor()
    >>> a.add(b"k", b"v")
    >>> a.add(b"db1", b"a value")
    >>> o = a.finalize(unique_items=True)
    >>> with open("example.ddb", "wb") as f:
    ...     o.dump(f)

A constructor can only be finalized once; calling
:meth:`~discodb.DiscoDBConstructor.finalize` again raises
:class:`discodb.DiscoDBError`.

.. _ddb_type:

**Which class comes back.** By default ``finalize()`` returns the bare C
extension type ``_DiscoDB``, which supports lookups, ``dump``/``dumps`` and
``dump_dict`` but none of the Python-layer conveniences. Pass
``ddb_type=DiscoDB`` to the constructor to get a full
:class:`discodb.DiscoDB` back - the class that also provides
:meth:`~discodb.DiscoDB.items`, lazy inquiries and pickling.
``DiscoDB({...})`` always gives you the full class.

.. doctest:: pythonapi

    >>> plain = discodb.DiscoDBConstructor()
    >>> plain.add(b"k", b"v")
    >>> type(plain.finalize()).__name__
    '_DiscoDB'
    >>> full = discodb.DiscoDBConstructor(ddb_type=DiscoDB)
    >>> full.add(b"k", b"v")
    >>> type(full.finalize()).__name__
    'DiscoDB'

.. _finalize_options:

Finalize options
----------------

``finalize()`` accepts three keyword arguments:

``unique_items``
    Drop duplicate key/value pairs. Without it, a repeated pair makes the
    database a *multiset*, and :meth:`~discodb.DiscoDB.query` is unavailable
    on multisets.

``disable_compression``
    Skip value compression, e.g. when the values are already compressed.
    DiscoDB may skip it on its own anyway when it is unlikely to pay off.

``hash_algo``
    Which minimal perfect hash to index the keys with: ``'bdz'`` (the
    default), ``'chd'``, ``'bmz'`` or ``'chm'``. The default is the one that
    measures smallest and fastest; the others are there for benchmarking.
    The choice is recorded in the file, so any build of discodb can read a
    database built with any of them.

.. doctest:: pythonapi

    >>> c = discodb.DiscoDBConstructor()
    >>> c.add(b"k", b"v")
    >>> db = c.finalize(unique_items=True, hash_algo='chd')

:meth:`~discodb.DiscoDB.hash_algo` reports what a database was built with.
Databases below the 25-key threshold are scanned linearly and carry no hash
at all, which is reported as ``'none'``:

.. doctest:: pythonapi

    >>> db.hash_algo()
    'none'
    >>> big = DiscoDB({b'key%d' % i: [b'v'] for i in range(100)})
    >>> big.hash_algo()
    'bdz'
    >>> DiscoDB({b'key%d' % i: [b'v'] for i in range(100)},
    ...         hash_algo='chd').hash_algo()
    'chd'

Loading the discodb from disk
-----------------------------------

.. doctest:: pythonapi

    >>> with open("example.ddb", "rb") as f:
    ...     ddb = discodb.DiscoDB.load(f)
    >>> sorted(ddb.keys())
    [b'db1', b'k']
    >>> sorted(ddb.values())
    [b'a value', b'v']

Lookups return lazy iterables that know their own size, so they can be counted
without being materialized:

.. doctest:: pythonapi

    >>> len(animals[b'mammals'])
    4
    >>> animals.get(b'reptiles') is None
    True
    >>> animals.peek(b'aquatic') in (b'goldfish', b'whale')
    True
    >>> b'pets' in animals
    True

Queries
-------

:meth:`~discodb.DiscoDB.query` evaluates a Boolean query and yields the values
of the matching keys. See :mod:`discodb.query` for the full language.

.. doctest:: pythonapi

    >>> sorted(animals.query(Q.parse('mammals & aquatic')))
    [b'whale']
    >>> sorted(animals.query(Q.parse('pets & ~aquatic')))
    [b'cat', b'dog']

Views
-----

A *view* is a fixed set of values that a query result is intersected with.
Build one with :meth:`~discodb.DiscoDB.make_view` and pass it to
:meth:`~discodb.DiscoDB.query`. Because the view is resolved to value ids once,
it is cheaper than filtering results in Python, and it can be reused across
queries.

.. doctest:: pythonapi

    >>> pets_only = animals.make_view([b'dog', b'cat'])
    >>> len(pets_only)
    2
    >>> sorted(animals.query(Q.parse('mammals'), view=pets_only))
    [b'cat', b'dog']
    >>> sorted(animals.query(Q.parse('mammals')))
    [b'cat', b'cow', b'dog', b'whale']

Merging multiple ddbs into a single ddb
---------------------------------------

.. doctest:: pythonapi

    >>> c = discodb.DiscoDBConstructor()  # combined ddb
    >>> c.add(b"k", b"2")  # feel free to add other keys before/after the merge
    >>> c.add(b"k", b"3")
    >>> with open("example.ddb", "rb") as f:
    ...     prior_ddb = discodb.DiscoDB.load(f)
    >>> c.merge(prior_ddb)
    >>> merged_output = c.finalize(unique_items=True)
    >>> sorted(merged_output[b'k'])
    [b'2', b'3', b'v']
    >>> with open("merged.ddb", "wb") as f:
    ...     merged_output.dump(f)

Multiple databases can be merged into one constructor. Note that the key order
of the result depends on the hash built at finalize time, so do not rely on the
order in which keys come back.

Overwriting DDB values during merge
-----------------------------------

Merging multiple ddbs into a single ddb where the values are replaced by a
single explicit value.

A DiscoDB contains key/value pairs. In the case where a key/static-value pair
is required (perhaps in a distributed index),
:meth:`~discodb.DiscoDBConstructor.merge_with_explicit_value` can be used
during the merge. Every key coming from that database will have the same
explicit static value afterwards.

.. doctest:: pythonapi

    >>> c = discodb.DiscoDBConstructor()
    >>> c.merge_with_explicit_value(prior_ddb, b"new_value_for_all_keys")
    >>> explicit = c.finalize(unique_items=True)
    >>> explicit.dump_dict() == {b'k': [b'new_value_for_all_keys'],
    ...                          b'db1': [b'new_value_for_all_keys']}
    True

Inverting a DDB
---------------

In cases where a ddb contains key/value pairs and it needs to be inverted to
value/key pairs (accessed by value rather than by key):

.. doctest:: pythonapi

    >>> c = discodb.DiscoDBConstructor()
    >>> c.invert(prior_ddb)
    >>> inverted_output = c.finalize(unique_items=True)
    >>> sorted(inverted_output.keys())
    [b'a value', b'v']
    >>> sorted(inverted_output[b'v'])
    [b'k']
    >>> with open("inverted.ddb", "wb") as f:
    ...     inverted_output.dump(f)

Dumping to a native dict
------------------------

DiscoDB memory maps the on-disk file, so the file can be quite large
(technically 2\ :sup:`64` bytes) without requiring excessive process memory.

In cases where memory allows it, as determined by the user, DiscoDB can load
its entire structure into a native python dictionary.

**warning** DiscoDB will make no effort to verify the size of the file can be
allocated into process memory as a dict.

It is up to the user to check the size of the ddb and compare to available
memory. Therefore it is by design that :code:`dump_dict` must be called
explicitly:

.. doctest:: pythonapi

    >>> ddb.dump_dict() == {b'k': [b'v'], b'db1': [b'a value']}
    True

Passing around DDB as in-memory buffers
---------------------------------------

This may largely defeat a key point of DiscoDB, in that DDBs can be generated
on systems with large memory and read on systems with low memory thanks to
memory mapping rather than loading the structure in its entirety.

Passing around memory buffers may be useful in a cross-language system where a
DDB is exchanged between a C application, a Python application and a Lua
application all accessing the same DDB structure.

In general, there may be better in-memory key value stores.

Use :meth:`~discodb.DiscoDB.dumps` on a **finalized** constructor to retrieve a
bytes buffer. Transfer those bytes by any means to another system, and load
them there with :meth:`discodb.DiscoDB.loads`.

.. doctest:: pythonapi

    >>> c = discodb.DiscoDBConstructor()
    >>> c.add(b"key", b"value")
    >>> o = c.finalize()
    >>> ddb_buffer = o.dumps()
    >>> type(ddb_buffer)
    <class 'bytes'>
    >>> restored = discodb.DiscoDB.loads(ddb_buffer)
    >>> restored.dump_dict()
    {b'key': [b'value']}

:class:`discodb.DiscoDB` objects also pickle, which serializes the same
buffer. Note this needs the Python class rather than the bare ``_DiscoDB``
returned by a default constructor - see :ref:`which class comes back
<ddb_type>` above:

.. doctest:: pythonapi

    >>> import pickle
    >>> pickle.loads(pickle.dumps(restored)).dump_dict()
    {b'key': [b'value']}
