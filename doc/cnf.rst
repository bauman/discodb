.. cnf:

cnf -- Conjunctive Normal Form (used by Query Language)
====================================================================

Both the Python API and C API will interpret CNF based queries into a
normalized form for queries.

Whatever you write is rewritten into a conjunction of disjunctions - an AND of
ORs - because that is the only shape the C layer evaluates. Two queries that
normalize to the same CNF are equal, however they were written:

.. doctest::

    >>> from discodb import Q
    >>> Q.parse('~(B | C)') == Q.parse('~B & ~C')
    True
    >>> Q.parse('(A & B) | C') == Q.parse('(A | C) & (B | C)')
    True
    >>> Q.parse('A & (B | (D & E))') == Q.parse('A & (B | D) & (B | E)')
    True

A normalized query round-trips through its own string form:

.. doctest::

    >>> Q.parse(str(Q.parse('a | b | c & d | e'))) == Q.parse('a | b | c & d | e')
    True

**Note:** only the *equality* above is guaranteed, not the exact text.
Clauses and the terms within them are held in sets, so ``str(Q.parse(...))``
may order them differently from one run to the next - ``'(C | A) & (C | B)'``
and ``'(A | C) & (B | C)'`` are the same query. Compare parsed queries with
``==``; never compare their rendered strings.
