#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""pack_onefile.py — 把一整棵资源目录打包成 AArch64 汇编 .incbin + manifest。

用途：onefile 是个自解压 ELF，把所有需要的文件（提权核心 ghostlock、
ghostlock.sh、Magisk payload ...）嵌进自身，运行时释放到 /data/local/tmp/。

输入:  staging 目录（保持目标机上的相对路径结构）
输出:  onefile_blob.S   —— 每个文件一个 .incbin 段，导出 <sym>_start/_end
       onefile_manifest.h —— C 数组 {路径, 模式, start, end, len}

用法:
    python pack_onefile.py <staging_dir> <out.S> <out.h>

注意: .incbin 路径写 staging 文件的绝对路径（用正斜杠），因为 clang 的 cwd
      是 lion-port/，而 staging 通常在其 build/ 子目录下。
"""
import os
import sys

def main():
    if len(sys.argv) != 4:
        sys.stderr.write(__doc__)
        return 2
    staging = os.path.abspath(sys.argv[1]).replace("\\", "/")
    out_s = sys.argv[2]
    out_h = sys.argv[3]

    files = []
    for root, dirs, names in os.walk(staging):
        dirs.sort()
        for name in sorted(names):
            full = os.path.join(root, name)
            rel = os.path.relpath(full, staging).replace("\\", "/")
            files.append((rel, full.replace("\\", "/")))
    # 稳定排序：路径短的优先、再按字典序，保证可复现
    files.sort(key=lambda x: (x[0].count("/"), x[0]))

    if not files:
        sys.stderr.write("pack_onefile: staging 目录为空\n")
        return 2

    # ---------- 生成汇编 ----------
    with open(out_s, "w", encoding="utf-8", newline="\n") as s:
        s.write("/* 由 tools/pack_onefile.py 生成，请勿手改。 */\n")
        s.write('.section .rodata\n')
        for i, (rel, full) in enumerate(files):
            s.write(f'.balign 16\n')
            s.write(f'.global of_{i}_start\n.type of_{i}_start, %object\n')
            s.write(f'of_{i}_start:\n.incbin "{full}"\n')
            s.write(f'.global of_{i}_end\n.type of_{i}_end, %object\n')
            s.write(f'of_{i}_end:\n.byte 0\n')

    # ---------- 生成 manifest 头 ----------
    with open(out_h, "w", encoding="utf-8", newline="\n") as h:
        h.write("/* 由 tools/pack_onefile.py 生成，请勿手改。 */\n")
        h.write("#ifndef ONEFILE_MANIFEST_H\n#define ONEFILE_MANIFEST_H\n\n")
        h.write("struct of_item {\n"
                "    const char *rel;      /* 相对 /data/local/tmp 的路径 */\n"
                "    const unsigned char *start, *end;\n"
                "    unsigned mode;        /* 释放后的权限位 */\n"
                "};\n\n")
        for i, (rel, _) in enumerate(files):
            h.write(f"extern const unsigned char of_{i}_start[], of_{i}_end[];\n")
        h.write("\nstatic const struct of_item OF_ITEMS[] = {\n")
        for i, (rel, _) in enumerate(files):
            # 目录里 .sh 与无扩展名可执行文件给 0755，其余 0644
            mode = "0755" if (rel.endswith(".sh") or "/" not in rel and rel == "ghostlock"
                              or rel.endswith("/ghostlock") or rel.endswith("/busybox")
                              or rel.endswith("/magisk") or rel.endswith("/magisk32")
                              or rel.endswith("/magiskboot") or rel.endswith("/magiskinit")
                              or rel.endswith("/magiskpolicy")) else "0644"
            h.write(f'    {{"{rel}", of_{i}_start, of_{i}_end, {mode}}},\n')
        h.write("};\n")
        h.write(f"#define OF_COUNT {len(files)}\n\n")
        h.write("#endif\n")

    print(f"pack_onefile: {len(files)} files -> {out_s}, {out_h}")
    for rel, _ in files:
        print(f"  {rel}")
    return 0

if __name__ == "__main__":
    sys.exit(main())
