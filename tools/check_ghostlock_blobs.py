#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""校验 ghostlock 里内嵌的 .so / hu 与仓库里的独立文件逐字节一致。

用途：`ghostlock` 是把已验证的载荷打包成的单文件；打包出错（比如构建顺序
反了、内嵌了旧的 exp64）时，光看大小是看不出来的。

用法:
    python check_ghostlock_blobs.py [repro/bin]
"""
import hashlib
import os
import sys

BIN = sys.argv[1] if len(sys.argv) > 1 else os.path.join(
    os.path.dirname(os.path.abspath(__file__)), "..", "repro", "bin")
G = os.path.join(BIN, "ghostlock")
S = os.path.join(BIN, "cve-2026-43499")
H = os.path.join(BIN, "hu")

g = open(G, "rb").read()
so = open(S, "rb").read()
hu = open(H, "rb").read()
print(f"ghostlock {len(g):,} B | .so {len(so):,} B | hu {len(hu):,} B")

fails = 0
i = g.find(so)
print("embedded .so offset:", hex(i) if i >= 0 else "NOT FOUND")
if i < 0:
    fails += 1
else:
    same = hashlib.sha256(g[i:i + len(so)]).digest() == hashlib.sha256(so).digest()
    print("  sha256 match:", same)
    fails += 0 if same else 1

j = g.find(hu)
print("embedded hu offset:", hex(j) if j >= 0 else "NOT FOUND")
if j < 0:
    fails += 1
else:
    same = g[j:j + len(hu)] == hu
    print("  bytes match:", same)
    fails += 0 if same else 1

print("OK" if fails == 0 else f"FAILED ({fails})")
sys.exit(0 if fails == 0 else 1)
