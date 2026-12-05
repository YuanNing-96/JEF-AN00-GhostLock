#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""把真机 `/proc/kallsyms` 的符号地址和 target.h 逐项比对。

输入：`tools/dump_live_kallsyms.sh` 在设备上跑出来的文本
      （每行: `name 16位十六进制地址 类型`）。

用法:
    # 设备上（root）:
    adb push tools/dump_live_kallsyms.sh /data/local/tmp/
    adb shell "su -c 'sh /data/local/tmp/dump_live_kallsyms.sh'" > live.txt
    # 本地:
    python compare_live.py live.txt lion-port/src/targets/OXF-AN00/target.h

退出码 0 = 全部一致。
"""
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
DUMP = sys.argv[1] if len(sys.argv) > 1 else os.path.join(
    HERE, "..", "docs", "logs", "03-kallsyms-live.txt")
TARGET = sys.argv[2] if len(sys.argv) > 2 else os.path.join(
    HERE, "..", "lion-port", "src", "targets", "OXF-AN00", "target.h")

live = {}
for line in open(DUMP, encoding="utf-8-sig"):
    p = line.split()
    if len(p) >= 2 and re.fullmatch(r"[0-9a-fA-F]{16}", p[1]):
        live[p[0]] = int(p[1], 16)
if "_text" not in live:
    sys.exit(f"{DUMP}: 缺少 _text 行")

base = live["_text"]
print(f"_text = {base:#x}")


def defs(path):
    d = {}
    for line in open(path, encoding="utf-8"):
        m = re.match(r"\s*#define\s+([A-Za-z_0-9]+)\s+(0x[0-9a-fA-F]+|[0-9]+)(?:ULL)?\s*"
                     r"(?:/\*.*\*/|//.*)?\s*$", line)
        if m:
            d[m.group(1)] = int(m.group(2), 0)
    return d


d = defs(TARGET)
MAP = {
    "selinux_state": "SELINUX_STATE_OFF",
    "selinux_avc": "SELINUX_AVC_OFF",
    "ashmem_misc": "ASHMEM_MISC_OFF",
    "ashmem_fops": "ASHMEM_FOPS_OFF",
    "init_task": "INIT_TASK_OFF",
    "init_cred": "INIT_CRED_OFF",
    "configfs_read_file": "CONFIGFS_READ_ITER_OFF",
    "configfs_write_bin_file": "CONFIGFS_BIN_WRITE_ITER_OFF",
    "noop_llseek": "NOOP_LLSEEK_OFF",
    "anon_pipe_buf_ops": "ANON_PIPE_BUF_OPS_OFF",
    "sysctl_bootid": "SLIDE_SYSCTL_BOOTID_OFF",
    "security_hook_heads": "SECURITY_HOOK_HEADS_OFF",
    "cred_jar": "CRED_JAR_SYM_OFF",
    "mem_section": "MEM_SECTION_OFF",
    "max_pfn": "MAX_PFN_OFF",
    "memblock": "MEMBLOCK_OFF",
    "nfulnl_logger": "SLIDE_NFULNL_LOGGER_OFF",
    "__per_cpu_offset": "PER_CPU_OFFSET_OFF",
    "__cpu_possible_mask": "CPU_POSSIBLE_MASK_OFF",
    "panic_on_warn": "PANIC_ON_WARN_OFF",
    "kmalloc_caches": "KMALLOC_CACHES_OFF",
    "_sdata": "DATA_DUMP_LO",
    "__bss_stop": "DATA_DUMP_HI",
    "hkip_uid_root_bits": "HKIP_UID_ROOT_BITS_OFF",
    "hkip_gid_root_bits": "HKIP_GID_ROOT_BITS_OFF",
}
fails = 0
print(f"{'symbol':26s} {'live offset':>12s} {'target.h':>12s}")
for sym, macro in MAP.items():
    if sym not in live:
        print(f"{sym:26s}   MISSING in live kallsyms")
        fails += 1
        continue
    off = live[sym] - base
    want = d.get(macro)
    ok = off == want
    fails += 0 if ok else 1
    print(f"{sym:26s} {off:#12x} {want:#12x}  {'OK' if ok else 'MISMATCH'}")

checks = [
    ("&ashmem_misc.fops == ashmem_misc+0x10",
     d["ASHMEM_MISC_FOPS_OFF"] == d["ASHMEM_MISC_OFF"] + 0x10),
    ("random_table[4].data == random_table+0x108",
     d["SLIDE_RANDOM_BOOT_ID_DATA_OFF"] == (live["random_table"] - base) + 0x108),
    ("worker_thread anchor", (live["worker_thread"] - base) == 0x102910),
    ("rcu_gp_kthread anchor", (live["rcu_gp_kthread"] - base) == 0x1e2974),
    ("slide caller == worker_thread+0x590",
     d["SLIDE_TRACEFS_WORKER_CALLER_OFF"] == 0x102910 + 0x590),
]
print()
for name, ok in checks:
    fails += 0 if ok else 1
    print(("  ok " if ok else "  !! ") + name)

print()
print("ALL OFFSETS MATCH LIVE KERNEL" if fails == 0 else f"FAILURES: {fails}")
sys.exit(0 if fails == 0 else 1)
