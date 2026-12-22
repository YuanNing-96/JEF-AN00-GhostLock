#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""从华为 BOOT.img 里把内核 Image 的内嵌 kallsyms 全表解出来。

为什么需要它：华为 release 内核不带 ELF 符号表，只带压缩过的 kallsyms。
本脚本按 Linux 5.10 的 kallsyms 内存布局（BASE_RELATIVE）把 20 万条符号
还原成 `偏移 = VA - _text` 的形式，供 derive_offsets.py 计算 target 偏移。

用法:
    python extract_kallsyms.py BOOT.img -o out/
      -> out/kernel.raw      解压后的内核 Image（file offset == VA - _text）
      -> out/symbols.txt     "name VA offset" 三列文本
      -> out/symbols.json    {name: [VA, ...]}

只依赖标准库（numpy 可选；没有 numpy 时自动退回慢速扫描）。
"""
import argparse
import gzip
import json
import os
import struct
import sys

KIMAGE_TEXT_BASE = 0xFFFFFFC010000000


def parse_boot_image(blob):
    """返回 (kernel_bytes, page_size)。只处理 Android bootimg v0/v2 风格头。"""
    if blob[:8] != b"ANDROID!":
        # 已经是裸 Image（比如从别的途径拿到的 boot_unpack 产物）
        return blob, 0
    kernel_size = struct.unpack_from("<I", blob, 8)[0]
    page_size = struct.unpack_from("<I", blob, 36)[0]
    if page_size not in (0x800, 0x1000, 0x2000, 0x4000, 0x8000, 0x10000):
        page_size = 0x800
    start = page_size
    return blob[start:start + kernel_size], page_size


def decompress_kernel(kbuf):
    if kbuf[:2] == b"\x1f\x8b":
        return gzip.decompress(kbuf)
    if kbuf[:4] == b"\x04\x22\x4d\x18":
        raise SystemExit("LZ4 压缩的内核：请先 `lz4 -d` 解压后重跑（或传裸 Image）")
    if kbuf[:6] == b"\xfd7zXZ\x00":
        raise SystemExit("XZ 压缩的内核：请先 `xz -d` 解压后重跑（或传裸 Image）")
    return kbuf  # 已经是裸 Image


def find_relative_base(raw):
    """定位 kallsyms_relative_base 与 num_syms。"""
    needle = struct.pack("<Q", KIMAGE_TEXT_BASE)
    cands = []
    i = raw.find(needle)
    while i >= 0:
        if i % 4 == 0 and i + 12 <= len(raw):
            num = struct.unpack_from("<I", raw, i + 8)[0]
            if 1000 < num < 1_000_000:
                prev = struct.unpack_from("<i", raw, i - 4)[0]
                if -1 < prev < len(raw):
                    cands.append((i, num))
        i = raw.find(needle, i + 1)
    if not cands:
        raise SystemExit("找不到 kallsyms_relative_base（内核不是 5.10 BASE_RELATIVE？）")
    # 真正的那个：向前 4*num 字节的 offsets 数组首项应为 0（_text 自己）
    for pos, num in cands:
        start = pos - 4 * num
        if start < 0:
            continue
        if struct.unpack_from("<i", raw, start)[0] == 0:
            return pos, num
    pos, num = cands[-1]
    return pos, num


def parse_names(raw, start, num):
    """解析 names 流，返回 (names 结束位置, [每条名称的 (起始, 长度)])。"""
    p = start
    out = []
    for _ in range(num):
        if p >= len(raw):
            return None
        l = raw[p]
        p += 1
        if l & 0x80:  # 6.x 的长符号名（本机型用不到，兼容一下）
            ll = l & 0x7F
            ln = 0
            for j in range(ll):
                ln |= raw[p] << (8 * j)
                p += 1
            l = ln
        out.append((p, l))
        p += l
    return p, out


def names_sane(raw, end, num):
    """markers 数组校验：markers[0]==0 且严格递增。

    Linux 的 kallsyms_markers[] 条目数是 (num_syms + 255) >> 8，不要再 +1。
    """
    if end % 4:
        end += (4 - end % 4)
    markers_n = (num + 255) >> 8
    if markers_n < 2 or end + 4 * markers_n > len(raw):
        return None
    markers = struct.unpack_from("<%dI" % markers_n, raw, end)
    if markers[0] != 0:
        return None
    for k in range(1, markers_n):
        if markers[k] <= markers[k - 1]:
            return None
    return markers


def find_token_index(raw, lo, hi):
    """在 [lo, hi) 里找 kallsyms_token_index：256 个递增 u16，首项 0。"""
    region = raw[lo:hi]
    n = len(region)
    if n < 600:
        return None
    try:
        import numpy as np
    except ImportError:
        np = None

    def validate(pos):
        ti = struct.unpack_from("<256H", raw, lo + pos)
        if ti[0] != 0:
            return False
        if ti[255] < 400 or ti[255] > 1800:
            return False
        diffs = [ti[k + 1] - ti[k] for k in range(255)]
        return all(1 <= d <= 64 for d in diffs)

    if np is not None:
        arr = np.frombuffer(region, dtype="<u2")
        if len(arr) > 256:
            d = (arr[1:].astype(np.int32) - arr[:-1].astype(np.int32))
            ok = ((d >= 1) & (d <= 64)).astype(np.int32)
            c = np.concatenate(([0], np.cumsum(ok)))
            hits = np.nonzero((c[255:] - c[:-255]) == 255)[0]
            for h in hits:
                if validate(int(h) * 2):
                    return lo + int(h) * 2
    for pos in range(0, n - 512, 2):
        if validate(pos):
            return lo + pos
    return None


def parse_token_table(raw, ti_pos):
    """给定 token_index 起点，反推 token_table 的起点。"""
    ti = struct.unpack_from("<256H", raw, ti_pos)
    for pad in range(0, 9):
        end = ti_pos - pad
        for start in range(end - 2048, end - 200):
            if start < 0:
                continue
            p = start
            toks = []
            ok = True
            for _ in range(256):
                e = raw.find(b"\0", p, p + 48)
                if e < 0:
                    ok = False
                    break
                toks.append(raw[p:e])
                p = e + 1
            if not ok or p != end:
                continue
            off = 0
            good = True
            for k in range(256):
                if ti[k] != off:
                    good = False
                    break
                off += len(toks[k]) + 1
            if good:
                return start, toks
    raise SystemExit("token_table 反推失败")


def main():
    global KIMAGE_TEXT_BASE
    ap = argparse.ArgumentParser()
    ap.add_argument("bootimg", help="BOOT.img 或裸 kernel Image")
    ap.add_argument("-o", "--out", default=".")
    ap.add_argument("--vaddr-base", type=lambda s: int(s, 0), default=KIMAGE_TEXT_BASE)
    args = ap.parse_args()
    if args.vaddr_base != KIMAGE_TEXT_BASE:
        KIMAGE_TEXT_BASE = args.vaddr_base

    blob = open(args.bootimg, "rb").read()
    kbuf, page = parse_boot_image(blob)
    raw = decompress_kernel(kbuf)
    os.makedirs(args.out, exist_ok=True)
    with open(os.path.join(args.out, "kernel.raw"), "wb") as f:
        f.write(raw)
    print(f"[+] boot page={page:#x} kernel_raw={len(raw):#x}")

    rb_pos, num = find_relative_base(raw)
    offsets = struct.unpack_from("<%di" % num, raw, rb_pos - 4 * num)
    print(f"[+] kallsyms_relative_base@{rb_pos:#x} num_syms={num}")

    # names 起点：relative_base+8 是 num_syms(u32)，之后可能有一小段对齐填充
    names_ok = None
    for delta in (12, 16, 20, 24):
        start = rb_pos + delta
        r = parse_names(raw, start, num)
        if not r:
            continue
        end, lst = r
        markers = names_sane(raw, end, num)
        if not markers:
            # 5.10 / Huawei 的部分 build 在 names 与 markers 之间按 8/16 字节对齐；
            # 例如 JEF-AN00 的 names 结束于 ...bcb，markers 实际在 ...bd0。
            for align in (8, 16, 32):
                e2 = end + ((align - end % align) % align)
                if e2 == end:
                    continue
                markers = names_sane(raw, e2, num)
                if markers:
                    end = e2
                    break
        if markers:
            names_ok = (start, end, lst, markers)
            break
    if not names_ok:
        raise SystemExit("names/markers 校验失败")
    names_start, names_end, lst, markers = names_ok
    print(f"[+] kallsyms_names@{names_start:#x} end={names_end:#x} markers={len(markers)}")

    ti_pos = find_token_index(raw, names_end + 4 * len(markers), names_end + 0x600000)
    if ti_pos is None:
        raise SystemExit("token_index 未找到")
    tok_start, tokens = parse_token_table(raw, ti_pos)
    print(f"[+] token_table@{tok_start:#x} token_index@{ti_pos:#x}")

    def addr(o):
        return KIMAGE_TEXT_BASE + o if o >= 0 else -o

    syms = {}
    txt = []
    for i in range(num):
        p, l = lst[i]
        name = b"".join(tokens[raw[p + j]] for j in range(l))
        name = name[1:]  # 展开结果首字节是符号类型字符 (T/t/d/b/r/...)，去掉
        try:
            s = name.decode("latin1")
        except Exception:
            s = repr(name)
        va = addr(offsets[i])
        syms.setdefault(s, []).append(va)
        txt.append(f"{s} {va:#018x} {va - KIMAGE_TEXT_BASE:#x}")

    with open(os.path.join(args.out, "symbols.txt"), "w", encoding="utf-8") as f:
        f.write("\n".join(txt) + "\n")
    json.dump({k: [f"{v:#x}" for v in vs] for k, vs in syms.items()},
              open(os.path.join(args.out, "symbols.json"), "w"))
    print(f"[+] {num} symbols / {len(syms)} unique -> {args.out}")
    for probe in ("_text", "commit_creds", "selinux_state", "ashmem_misc", "ashmem_fops"):
        if probe in syms:
            print(f"    {probe:20s} {syms[probe][0]:#x} ({syms[probe][0]-KIMAGE_TEXT_BASE:#x})")


if __name__ == "__main__":
    main()
