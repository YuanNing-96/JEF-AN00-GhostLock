#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""用 extract_kallsyms.py 的产物核对 OXF-AN00 的 target.h。

做三件事：
  1) 从 symbols.json 计算全部「符号型」偏移，和 target.h 里的 #define 比对；
  2) 用 kernel.raw 里的**静态数据**反证结构体偏移（不需要 DWARF）：
       init_task / init_cred / ashmem_misc / random_table[4].data；
  3) 打印差异表，任一不符即 exit 1。

用法:
    python derive_offsets.py --symbols out/symbols.json \
        --raw out/kernel.raw \
        --target-h lion-port/src/targets/OXF-AN00/target.h
"""
import argparse
import json
import re
import struct
import sys

BASE = 0xFFFFFFC010000000


def load_defs(path):
    d = {}
    for line in open(path, encoding="utf-8"):
        m = re.match(
            r"\s*#define\s+([A-Za-z_0-9]+)\s+(0x[0-9a-fA-F]+|[0-9]+)(?:ULL)?\s*"
            r"(?:/\*.*\*/|//.*)?\s*$",
            line,
        )
        if m:
            d[m.group(1)] = int(m.group(2), 0)
    return d


# ---- 符号型偏移：macro -> kallsyms symbol ----
SYMBOLIC = [
    ("ASHMEM_MISC_OFF", "ashmem_misc"),
    ("ASHMEM_FOPS_OFF", "ashmem_fops"),
    ("ASHMEM_IOCTL_OFF", "ashmem_ioctl"),
    ("ASHMEM_COMPAT_IOCTL_OFF", "compat_ashmem_ioctl"),
    ("ASHMEM_MMAP_OFF", "ashmem_mmap"),
    ("ASHMEM_OPEN_OFF", "ashmem_open"),
    ("ASHMEM_RELEASE_OFF", "ashmem_release"),
    ("ASHMEM_SHOW_FDINFO_OFF", "ashmem_show_fdinfo"),
    ("CONFIGFS_READ_ITER_OFF", "configfs_read_file"),
    ("CONFIGFS_BIN_WRITE_ITER_OFF", "configfs_write_bin_file"),
    ("NOOP_LLSEEK_OFF", "noop_llseek"),
    ("INIT_TASK_OFF", "init_task"),
    ("ROOT_TASK_GROUP_OFF", "root_task_group"),
    ("INIT_CRED_OFF", "init_cred"),
    ("MEMSTART_ADDR_OFF", "memstart_addr"),
    ("MEM_SECTION_OFF", "mem_section"),
    ("MAX_PFN_OFF", "max_pfn"),
    ("MEMBLOCK_OFF", "memblock"),
    ("SECURITY_HOOK_HEADS_OFF", "security_hook_heads"),
    ("TASK_STRUCT_CACHEP_OFF", "task_struct_cachep"),
    ("CRED_JAR_SYM_OFF", "cred_jar"),
    ("MM_CACHEP_OFF", "mm_cachep"),
    ("SLAB_CACHES_OFF", "slab_caches"),
    ("CORE_PATTERN_OFF", "core_pattern"),
    ("RUNQUEUES_OFF", "runqueues"),
    ("PER_CPU_OFFSET_OFF", "__per_cpu_offset"),
    ("CPU_POSSIBLE_MASK_OFF", "__cpu_possible_mask"),
    ("PANIC_ON_WARN_OFF", "panic_on_warn"),
    ("KMALLOC_CACHES_OFF", "kmalloc_caches"),
    ("ANON_PIPE_BUF_OPS_OFF", "anon_pipe_buf_ops"),
    ("SELINUX_STATE_OFF", "selinux_state"),
    ("SELINUX_ENFORCING_OFF", "selinux_state"),
    ("SELINUX_AVC_OFF", "selinux_avc"),
    ("AUDIT_INITIALIZED_OFF", "audit_initialized"),
    ("AUDIT_ENABLED_OFF", "audit_enabled"),
    ("SLIDE_NFULNL_LOGGER_OFF", "nfulnl_logger"),
    ("SLIDE_SYSCTL_BOOTID_OFF", "sysctl_bootid"),
    ("HKIP_UID_ROOT_BITS_OFF", "hkip_uid_root_bits"),
    ("HKIP_GID_ROOT_BITS_OFF", "hkip_gid_root_bits"),
    ("ASHMEM_IOCTL_JT_OFF", "ashmem_ioctl.cfi_jt"),
    ("ASHMEM_COMPAT_IOCTL_JT_OFF", "compat_ashmem_ioctl.cfi_jt"),
    ("ASHMEM_MMAP_JT_OFF", "ashmem_mmap.cfi_jt"),
    ("ASHMEM_OPEN_JT_OFF", "ashmem_open.cfi_jt"),
    ("ASHMEM_RELEASE_JT_OFF", "ashmem_release.cfi_jt"),
    ("ASHMEM_SHOW_FDINFO_JT_OFF", "ashmem_show_fdinfo.cfi_jt"),
    ("ASHMEM_LLSEEK_JT_OFF", "ashmem_llseek.cfi_jt"),
    ("CONFIGFS_READ_FILE_JT_OFF", "configfs_read_file.cfi_jt"),
    ("CONFIGFS_WRITE_BIN_FILE_JT_OFF", "configfs_write_bin_file.cfi_jt"),
    ("NOOP_LLSEEK_JT_OFF", "noop_llseek.cfi_jt"),
]

# ---- 派生值 ----
DERIVED = {
    "ASHMEM_MISC_FOPS_OFF": ("ASHMEM_MISC_OFF", 0x10),   # miscdevice.fops @+0x10
    "_end": ("_end", 0),
}
DERIVED_SYMBOL = {
    "DATA_DUMP_LO": "_sdata",
    "DATA_DUMP_HI": "__bss_stop",
    "SLIDE_LOGGERS_0_1_OFF": "loggers",   # loggers[0][1] = loggers + 8
}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--symbols", required=True)
    ap.add_argument("--raw", required=True)
    ap.add_argument("--target-h", required=True)
    ap.add_argument("--base", type=lambda s: int(s, 0), default=BASE)
    args = ap.parse_args()

    syms = json.load(open(args.symbols))
    raw = open(args.raw, "rb").read()
    defs = load_defs(args.target_h)
    base = args.base

    def off(name):
        v = syms.get(name)
        if not v:
            return None
        return int(v[0], 16) - base

    fails = []

    def check(macro, expect, how=""):
        got = defs.get(macro)
        if got is None:
            fails.append(f"{macro}: target.h 未定义（应为 {expect:#x}）")
            print(f"  !! {macro:32s} 未定义   want {expect:#x}")
            return
        if got != expect:
            fails.append(f"{macro}: target.h={got:#x} 应为 {expect:#x}")
            print(f"  !! {macro:32s} {got:#x} != {expect:#x}  {how}")
        else:
            print(f"  ok {macro:32s} {got:#x}")

    print("== 符号型偏移 ==")
    for macro, sym in SYMBOLIC:
        o = off(sym)
        if o is None:
            fails.append(f"{macro}: kallsyms 里没有 {sym}")
            print(f"  !! {macro:32s} 缺符号 {sym}")
            continue
        check(macro, o, f"({sym})")
    if "ASHMEM_MISC_OFF" in defs:
        check("ASHMEM_MISC_FOPS_OFF", defs["ASHMEM_MISC_OFF"] + 0x10, "(ashmem_misc+0x10)")
    for macro, sym in DERIVED_SYMBOL.items():
        o = off(sym)
        if o is None:
            fails.append(f"{macro}: 缺 {sym}")
            continue
        if macro == "SLIDE_LOGGERS_0_1_OFF":
            o += 8
        check(macro, o, f"({sym})")

    print("\n== 结构体偏移（用镜像静态数据反证）==")

    def q(a):
        return struct.unpack_from("<Q", raw, a - base)[0]

    def u32(a):
        return struct.unpack_from("<I", raw, a - base)[0]

    it = base + defs["INIT_TASK_OFF"]
    ic = base + defs["INIT_CRED_OFF"]
    am = base + defs["ASHMEM_MISC_OFF"]
    iun = off("init_user_ns")

    checks = [
        ("init_task.tasks 自环", q(it + defs["TS_TASKS_OFF"]) == it + defs["TS_TASKS_OFF"]),
        ("init_task.pid == 0", u32(it + defs["TS_PID_OFF"]) == 0),
        ("init_task.tgid == 0", u32(it + defs["TS_TGID_OFF"]) == 0),
        ("init_task.real_cred == init_cred", q(it + defs["TS_REAL_CRED_OFF"]) == ic),
        ("init_task.cred == init_cred", q(it + defs["TS_CRED_OFF"]) == ic),
        ("init_task.comm == 'swapper'",
         raw[it + defs["TS_COMM_OFF"] - base: it + defs["TS_COMM_OFF"] - base + 8] == b"swapper\0"),
        ("init_task.pi_blocked_on == 0", q(it + defs["TS_PI_BLOCKED_ON_OFF"]) == 0),
        ("init_cred.usage == 4", u32(ic) == 4),
        ("init_cred.cap_permitted 全 1", q(ic + defs["CRED_CAP_PERMITTED_OFF"]) == 0x1FFFFFFFFFF),
        ("init_cred.cap_effective 全 1", q(ic + defs["CRED_CAP_EFFECTIVE_OFF"]) == 0x1FFFFFFFFFF),
        ("init_cred.security == 0", q(ic + defs["CRED_SECURITY_OFF"]) == 0),
        ("init_cred.user_ns == init_user_ns",
         iun is not None and q(ic + defs["CRED_USER_NS_OFF"]) == base + iun),
        ("ashmem_misc.name -> 'ashmem'",
         raw[q(am + 0x08) - base: q(am + 0x08) - base + 7] == b"ashmem\0"),
        ("ashmem_misc.fops == ashmem_fops",
         q(am + 0x10) == base + defs["ASHMEM_FOPS_OFF"]),
        ("random_table[4].data == sysctl_bootid",
         q(base + defs["SLIDE_RANDOM_BOOT_ID_DATA_OFF"]) == base + defs["SLIDE_SYSCTL_BOOTID_OFF"]),
    ]
    for name, ok in checks:
        print(("  ok " if ok else "  !! ") + name)
        if not ok:
            fails.append(name)

    print()
    if fails:
        print(f"FAILED ({len(fails)}):")
        for f in fails:
            print("  -", f)
        return 1
    print("ALL OK: target.h 与内核镜像一致")
    return 0


if __name__ == "__main__":
    sys.exit(main())
