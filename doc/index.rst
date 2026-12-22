.. _discodb:

:mod:`discodb` -- An efficient, immutable, persistent mapping object
====================================================================

`discodb` is comprised of a low-level data structure implemented in C,
and a high-level :class:`discodb.DiscoDB` class which exposes a dict-like
interface for using the low-level data structure from Python. In contrast to
Python's builtin dict object, DiscoDB can handle tens of millions of
key-value pairs without consuming gigabytes of memory.

In addition to basic key-value mappings, DiscoDB supports evaluation of
Boolean queries expressed in `Conjunctive Normal Form`_ (see
:class:`discodb.Q` below). All queries are evaluated lazily using iterators,
so you can handle gigabytes of data in Python with ease.

DiscoDBs are `persistent`_, which means that once created in memory,
they can be easily compressed, serialized and written to a file.  The benefit
of this is that after they have been persisted, instantiating them from disk
and key lookups are lightning-fast operations, thanks to `memory mapping
<http://en.wikipedia.org/wiki/Memory-mapped_file>`_.

DiscoDBs are also `immutable`_, which means that once they are created,
they cannot be modified. A benefit of immutability is that the full key-space
is known when DiscoDB is built, which makes it possible to use `perfect
hashing <http://en.wikipedia.org/wiki/Perfect_hash_function>`_ for fast
*O(1)* key lookups. Specifically, DiscoDB relies on the `CMPH library
<http://cmph.sourceforge.net/>`_ for building minimal perfect hash functions.
Which of CMPH's algorithms is used can be chosen per database; the default is
the one that measures smallest and fastest (see :ref:`finalize options
<finalize_options>` in the Python API).

DiscoDB compresses values first by replacing duplicate entries with references
to a singe unique entry and then by compressing unique entries with a fast
compression algorithm based on `Huffman Coding
<http://en.wikipedia.org/wiki/Huffman_coding>`_. The main benefit of this
approach is that each value can be random accessed efficiently while achieving
reasonable compression ratios, thanks to statistics collected from all the data.
This means that you can have lots of redundancy, e.g. common prefixes, in your
values without having to worry about space consumption.

The format of a DiscoDB file essentially looks like this:

.. image:: images/discodb_format.png

The benefits of these properties are realized when you need repeated,
random-access to data, especially when the dataset is too large to fit in
memory at once.

Install
-------

DiscoDB links the `CMPH library <http://cmph.sourceforge.net/>`_ (v2.0.2 is
the pinned version) dynamically. It is deliberately **not** vendored, so that
DiscoDB's own license stays clean.

Nothing needs installing by hand: the builds fetch the pinned release from
upstream, verify it against a SHA-256, and build it from source. The released
wheels already carry it, so ``pip install pydiscodb`` needs nothing extra.

Building from a checkout without a libcmph of your own:

.. code-block:: bash

    sudo ./scripts/build-cmph.sh   # any platform; installs into /usr/local

To build against a libcmph you already have, set ``CMPH_PREFIX`` instead
(for example ``CMPH_PREFIX=/opt/homebrew``).

Python
~~~~~~

The package is on PyPI as **pydiscodb** - the ``discodb`` name was already
taken. The module you import is still ``discodb``:

.. code-block:: bash

    pip install pydiscodb

To build it from a checkout instead:

.. code-block:: bash

    python3 -m build
    python3 -m pip install dist/*.whl

C library and command line tools
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~

.. code-block:: bash

    mkdir cmake-build && cd cmake-build
    cmake -DCMAKE_INSTALL_PREFIX=/usr/local -DCMAKE_BUILD_TYPE=Release ..
    cmake --build .
    ctest
    cmake --install .

This installs ``libdiscodb``, the public headers, and the command line tools
``ddb_create``, ``ddb_query``, ``ddb_merge`` and ``ddb_invert``
(see :ref:`cli`).

Two options are worth knowing about:

``-Duse-system-cmph=ON``
    Link a libcmph that is already installed rather than building the pinned
    release, and install nothing of it. The default bundles CMPH, which is
    convenient but means the build redistributes an LGPL library; this option
    is the one to use for distro packaging, where libcmph is packaged
    separately. See the comment at the top of ``cmake/Cmph.cmake``.

``-Dlgpl-is-ok=ON``
    Use the original LGPL ``SuperFastHash`` key hash instead of the
    permissively licensed default.

Example
-------

Here is a simple example that builds a simple discodb and queries it.
Note that keys and values are **bytes**:

.. testsetup:: index

    import os, tempfile
    os.chdir(tempfile.mkdtemp())

.. doctest:: index

    >>> from discodb import DiscoDB, Q

    >>> data = {b'mammals': [b'cow', b'dog', b'cat', b'whale'],
    ...         b'pets': [b'dog', b'cat', b'goldfish'],
    ...         b'aquatic': [b'goldfish', b'whale']}

    >>> db = DiscoDB(data)  # create an immutable discodb object

    >>> sorted(db.keys())
    [b'aquatic', b'mammals', b'pets']
    >>> sorted(db[b'pets'])
    [b'cat', b'dog', b'goldfish']
    >>> sorted(db.query(Q.parse('mammals & aquatic')))
    [b'whale']
    >>> sorted(db.query(Q.parse('pets & ~aquatic')))
    [b'cat', b'dog']
    >>> sorted(db.query(Q.parse('pets | aquatic')))
    [b'cat', b'dog', b'goldfish', b'whale']

    >>> with open('animals.ddb', 'wb') as f:  # dump discodb to a file
    ...     db.dump(f)

For more detailed information on querying, see :mod:`discodb.query`.

Notes
-----

- DiscoDB stores only one copy of each unique value. Thus using the same
  value multiple times is very cheap. Applications should utilize this feature
  to maximize space and time efficiency.

- DiscoDB sorts key-value pairs internally, so no pre-sorting is needed. You can
  request DiscoDB to remove duplicate key-value pairs automatically by setting
  ``unique_items=True`` in the DiscoDB constructor.

- DiscoDB does not compress values which are smaller than four bytes. DiscoDB may
  also decide to disable compression if it is not likely to be beneficial.
  This doesn't affect in DiscoDB behavior in any way. You can
  disable compression explicitly, e.g. if your values are already compressed, by
  setting ``disable_compression=True`` in the DiscoDB constructor.

- Databases with fewer than 25 keys skip the perfect hash entirely and are
  scanned linearly, which is why :meth:`discodb.DiscoDB.hash_algo` reports
  ``'none'`` for small databases.

- Value lists can be empty, in which case DiscoDB becomes an efficient set
  data structure.

- Keys and values are arbitrary byte sequences (see size limitations
  below); :class:`str` is rejected. For instance, you can save a serialized
  DiscoDB, as produced by :meth:`discodb.DiscoDB.dumps`, in another DiscoDB to
  build a tree of DiscoDBs!

- If any of the keys contains duplicate values, the whole DiscoDB is tagged to
  contain `multisets <http://en.wikipedia.org/wiki/Multiset>`_. In the multiset
  mode :meth:`discodb.DiscoDB.query` is not available, as it is not clear
  currently how duplicate values should be handled in queries. However, looking up a
  single key works as usual, so applications can freely utilize the multiset
  feature (which is very efficient, as noted above) if complex queries are not needed.

- A single DiscoDB object has the following limitations:
    - Maximum number of keys, 2\ :sup:`32`
    - Maximum number of unique values, 2\ :sup:`32`
    - Maximum number of values, 2\ :sup:`64`
    - Maximum size of a key/value, 2\ :sup:`32` bytes (4G)
    - Maximum size of a DiscoDB object, 2\ :sup:`64` bytes

  In many cases it makes sense to have several (distributed) small or
  medium-size DiscoDBs with millions of keys at most, instead of having a
  single DiscoDB with hundreds of millions of keys and values, although it is
  technically possible. Run your own benchmarks to find the optimal size for
  your application.

Python API
----------

.. automodule:: discodb
   :members:

See Also
--------

.. toctree::
   :maxdepth: 2
   :caption: Contents:

   pythonapi
   capi
   cli
   luaapi
   cnf
   query
   structure



.. _conjunctive normal form: http://en.wikipedia.org/wiki/Conjunctive_normal_form
.. _immutable: http://en.wikipedia.org/wiki/Immutable_object
.. _persistent: http://en.wikipedia.org/wiki/Persistent_data_structure
