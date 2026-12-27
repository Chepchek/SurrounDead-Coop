"""Checks the parameters of every sdc_net handler.

sdc_net calls a handler as handler(fields, sender_pc), on a client too (there
the sender is its own controller). In 0.12.2 - 0.12.6 the LOOK handler was
on_look(f, replay): the controller landed in `replay`, every look was dropped
and clients saw other players bald. So the 2nd parameter of a handler is the
sender (pc) or unused (_), and an own extra parameter comes 3rd or later.

usage: python check_net_handlers.py <scripts dir>
"""
import glob
import os
import re
import sys

bad = found = 0
for path in sorted(glob.glob(os.path.join(sys.argv[1], "*.lua"))):
    src = open(path, encoding="utf-8").read()
    for m in re.finditer(r"\bnet\.on\(\s*([\w.\"]+)\s*,\s*(?:function\s*\(([^)]*)\)|([\w.]+))", src):
        kind, params, name = m.groups()
        if params is None:
            n = re.escape(name)
            d = (re.search(r"function\s+" + n + r"\s*\(([^)]*)\)", src)
                 or re.search(r"(?<![\w.])" + n + r"\s*=\s*function\s*\(([^)]*)\)", src))
            params = d.group(1) if d else None
        found += 1
        where = f"{os.path.basename(path)}:{src.count(chr(10), 0, m.start()) + 1} {kind}"
        if params is None:
            print(f"FAIL {where}: handler {name} not found")
            bad += 1
            continue
        p = [x.strip() for x in params.split(",")]
        if len(p) > 1 and p[1] not in ("pc", "_"):
            print(f"FAIL {where}: 2nd parameter is '{p[1]}', but sdc_net passes the sender there")
            bad += 1
if found < 100:
    print(f"FAIL only {found} handlers found: the pattern no longer matches the code")
    bad += 1
print(f"net handlers: {found} checked, {bad} failed")
sys.exit(1 if bad else 0)
