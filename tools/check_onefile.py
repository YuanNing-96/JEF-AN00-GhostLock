#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""校验 onefile 里内嵌的全部资源与源文件逐字节一致。

打包出错（构建顺序反了、漏文件、内嵌旧副本）时，光看大小看不出来。
本脚本按 pack_onefile.py 的同一套遍历顺序，逐个文件在 onefile 二进制里
查找完整字节序列；.incbin 段之间的对齐填充不影响单个文件内容的连续性。

用法:
    python check_onefile.py <onefile_binary> <staging_dir>
"""
import hashlib
import os
import sys

def collect(staging):
    files = []
    for root, dirs, names in os.walk(staging):
        dirs.sort()
        for name in sorted(names):
            full = os.path.join(root, name)
            rel = os.path.relpath(full, staging).replace("\\", "/")
            files.append((rel, full))
    files.sort(key=lambda x: (x[0].count("/"), x[0]))
    return files

def main():
    if len(sys.argv) != 3:
        sys.stderr.write(__doc__)
        return 2
    onefile = sys.argv[1]
    staging = sys.argv[2]
    blob = open(onefile, "rb").read()
    files = collect(staging)

    print(f"onefile {len(blob):,} B | {len(files)} embedded files")
    fails = 0
    prev_end = 0
    for rel, full in files:
        data = open(full, "rb").read()
        idx = blob.find(data, prev_end)
        if idx < 0:
            # 回退：从头再找一次（应对段顺序与 find 游标不一致）
            idx = blob.find(data)
        sha = hashlib.sha256(data).hexdigest()[:12]
        if idx < 0:
            print(f"  [FAIL] {rel} ({len(data):,} B, sha={sha}) NOT FOUND")
            fails += 1
        else:
            prev_end = idx + len(data)
            print(f"  [ok]   {rel} ({len(data):,} B, sha={sha}) @ {hex(idx)}")

    print("OK" if fails == 0 else f"FAILED ({fails})")
    return 0 if fails == 0 else 1

if __name__ == "__main__":
    sys.exit(main())
