"""
Post-build check for a freshly built wheel, run by cibuildwheel's test-command.

Deliberately exercises the parts that depend on libcmph being present and
loadable at runtime -- constructing a database goes through the minimal perfect
hash -- so a wheel whose bundled libcmph failed to vendor in fails here rather
than on a user's machine.
"""
import sys

from discodb import DiscoDB, Q

db = DiscoDB({b'mammals': [b'cow', b'dog'], b'birds': [b'crow']})

assert sorted(db[b'mammals']) == [b'cow', b'dog'], sorted(db[b'mammals'])
assert sorted(db.query(Q.parse('mammals | birds'))) == [b'cow', b'crow', b'dog']
assert sorted(db.keys()) == [b'birds', b'mammals']

# Round-trip through the on-disk format, which is the whole point of the library.
dumped = db.dumps()
assert sorted(DiscoDB.loads(dumped)[b'birds']) == [b'crow']

print(f"smoke test OK on {sys.platform}, python {sys.version.split()[0]}")
