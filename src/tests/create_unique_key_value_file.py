"""Generate a key-value file with an exact number of *distinct* keys.

create_large_random_key_value_file.py draws both sides from a fixed range, so
its key set saturates at 80,000 keys no matter how many lines are requested -
useful for volume and duplicate handling, but it cannot grow the key index.
This one guarantees exactly NUM_KEYS distinct keys, which is what benchmarking
the key index (the cmph minimal perfect hash) needs.

Each key is random lowercase letters followed by its ordinal, so keys are
unique by construction - the letters and the digits cannot run together - while
still varying in length.

Value length steers compression, which discodb enables only when the unique
values total at least 5MB and average at least 6 bytes
(COMPRESS_MIN_TOTAL_SIZE and COMPRESS_MIN_AVG_VALUE_SIZE in ddb_internal.h):

    --value-length 5    below the average, compression stays off
    --value-length 12   compression turns on once there are enough keys

--values-per-key emits several values for the same key, for the many-items,
few-keys shape. Confirm what came out with: ddb_query <db> -info

    python3 create_unique_key_value_file.py keys2m.txt 2000000 --value-length 5
    ddb_create keys2m.ddb keys2m.txt
"""
from argparse import ArgumentParser, RawDescriptionHelpFormatter
from random import Random
from string import ascii_lowercase

parser = ArgumentParser(description=__doc__,
                        formatter_class=RawDescriptionHelpFormatter)
parser.add_argument("output", help="file to write")
parser.add_argument("num_keys", type=int, help="number of distinct keys")
parser.add_argument("--key-length", type=int, default=8,
                    help="letters before the ordinal (default: 8)")
parser.add_argument("--value-length", type=int, default=8,
                    help="value length in bytes (default: 8)")
parser.add_argument("--values-per-key", type=int, default=1,
                    help="lines per key (default: 1)")
parser.add_argument("--seed", type=int, default=11,
                    help="for reproducible files (default: 11)")
args = parser.parse_args()

rnd = Random(args.seed)
lines = 0

with open(args.output, "w") as f:
    for i in range(args.num_keys):
        key = "".join(rnd.choices(ascii_lowercase, k=args.key_length)) + str(i)
        for _ in range(args.values_per_key):
            value = "".join(rnd.choices(ascii_lowercase, k=args.value_length))
            f.write(f"{key} {value}\n")
            lines += 1

print(f"{args.num_keys} distinct keys, {lines} key-value pairs "
      f"written to {args.output}")
