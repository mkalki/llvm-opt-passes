#!/usr/bin/env python3
"""Static instruction count of function bodies in a textual LLVM IR file (.ll).

Usage: count_ir.py file.ll        prints the total number of instructions
       count_ir.py -v file.ll     also prints one line per function

Counted: every line inside a `define ... {` ... `}` body that is an instruction.
Not counted: declarations, global variables, metadata, block labels, blank lines
and comments. A text scan is enough here: opt/clang print one instruction per line.
"""
import re
import sys

LABEL = re.compile(r"^[\w.$-]+:")        # "for.body:" or "12:" at the start of a line
DEFINE = re.compile(r"^define\b.*@([\w.$-]+)\(")


def count(path):
    counts = {}       # function name -> instruction count, in file order
    current = None
    with open(path) as f:
        for raw in f:
            line = raw.strip()
            if current is None:
                m = DEFINE.match(line)
                if m and line.endswith("{"):
                    current = m.group(1)
                    counts[current] = 0
                continue
            if line == "}":
                current = None
                continue
            if not line or line.startswith(";") or LABEL.match(line):
                continue
            counts[current] += 1
    return counts


def main(argv):
    verbose = "-v" in argv
    files = [a for a in argv[1:] if a != "-v"]
    if len(files) != 1:
        print(__doc__, file=sys.stderr)
        return 2
    counts = count(files[0])
    if verbose:
        for name, n in counts.items():
            print(f"{n:6d}  {name}")
    print(sum(counts.values()))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
