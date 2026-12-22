.. query:

query -- Access methods to DiscoDB
====================================================================

Overview of access methods.

Every example on this page is executed when the documentation is built
(``make doctest``), so the outputs below are the ones the current version
actually produces.

Keys and values are **bytes**. Passing :class:`str` raises ``TypeError``,
so all queries below operate on byte strings, and results come back as
byte strings.

The examples share this database:

.. doctest::

    >>> from discodb import DiscoDB, Q
    >>> d = DiscoDB({b'A': [b'B', b'C'],
    ...              b'B': [b'D'],
    ...              b'C': [b'E'],
    ...              b'D': [b'F'],
    ...              b'E': [b'G']})

A query returns a lazy iterable rather than a list, so the examples sort the
results to make them printable and stable.

Direct Access
-------------
The same path as the default getter

.. doctest::

    >>> sorted(d.query(Q.parse('A')))
    [b'B', b'C']

Indirect Access
---------------
Gather the values which are accessed by the value at the named key

1) A points to B and C
2) B points to D
3) C points to E

therefore :code:`*A` points to :code:`[D, E]`

.. doctest::

    >>> sorted(d.query(Q.parse('*A')))
    [b'D', b'E']


Double Indirect Access
----------------------

:code:`**A`

1) A points to B and C
2) B points to D (first indirect)
3) D points to F (second indirect)
4) C points to E (first indirect)
5) E points to G (second indirect)

therefore :code:`**A` points to :code:`[F, G]`

.. doctest::

    >>> sorted(d.query(Q.parse('**A')))
    [b'F', b'G']


Arbitrary Depth Indirects
-------------------------

DiscoDB can execute arbitrary depth queries.

:code:`***A`

1) A points to B and C
2) B points to D (first indirect)
3) D points to F (second indirect)
4) C points to E (first indirect)
5) E points to G (second indirect)
6) F is not a valid key (third indirect)
7) G is not a valid key (third indirect)

therefore :code:`***A` points to :code:`[ ]`

.. doctest::

    >>> sorted(d.query(Q.parse('***A')))
    []
    >>> sorted(d.query(Q.parse('****A')))
    []

**Note:** once the expansion runs past the last linkage in the database there
is nothing left to combine, and :code:`Q.parse` raises :code:`TypeError`:

.. doctest::

    >>> sorted(d.query(Q.parse('*****A')))  # doctest: +IGNORE_EXCEPTION_DETAIL
    Traceback (most recent call last):
      ...
    TypeError: reduce() of empty iterable with no initial value

(the wording of that message differs between Python versions - only the
``TypeError`` is part of the behaviour)


Or Operation
------------
Gather the values by any of the keys

1) A points to B and C
2) B points to D

therefore :code:`A | B` points to :code:`[B, C, D]`

.. doctest::

    >>> sorted(d.query(Q.parse('A | B')))
    [b'B', b'C', b'D']

Mixing Indirects with Logical
-----------------------------

.. doctest::

    >>> sorted(d.query(Q.parse('*A | B')))
    [b'D', b'E']
    >>> sorted(d.query(Q.parse('**A | *B')))
    [b'F', b'G']

Meta Queries
------------

Metaqueries document how DiscoDB arrived at the result of the query.

This may be helpful when the CNF parser rearranges the query prior to runtime -
the clauses reported back are the ones that were actually evaluated, which is
why the expansions below are not written the way they were typed.

The *order of the terms within a clause is not part of the contract*: a clause
that evaluates ``B`` and ``C`` may render as either ``'B | C'`` or ``'C | B'``
from run to run. The helper below sorts the terms so the results are stable to
compare.

.. doctest::

    >>> def clauses(metaquery):
    ...     return sorted((sorted(str(clause).split(' | ')), sorted(values))
    ...                   for clause, values in metaquery)

    >>> clauses(d.metaquery(Q.parse('A')))
    [(['A'], [b'B', b'C'])]
    >>> clauses(d.metaquery(Q.parse('*A')))
    [(['B'], [b'D']), (['C'], [b'E'])]
    >>> clauses(d.metaquery(Q.parse('A | B')))
    [(['A', 'B'], [b'B', b'C', b'D'])]
    >>> clauses(d.metaquery(Q.parse('*A | B')))
    [(['B'], [b'D']), (['B', 'C'], [b'D', b'E'])]
    >>> clauses(d.metaquery(Q.parse('**A | *B')))
    [(['D'], [b'F']), (['D', 'E'], [b'F', b'G'])]
