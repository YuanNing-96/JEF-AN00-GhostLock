#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""JEF-AN00 快速自检：target.h 与从 kallsyms 推导的期望值逐项比对，
再（可选）检查编译产物里是否真的带上了 JEF 的常量与标签。

用法:
    python verify_offsets_jef.py                      # 只查 target.h
    python verify_offsets_jef.py --binary repro/bin/cve-2026-43499
    python verify_offsets_jef.py --clang <clang> --build-dir <lion-port>   # 预处理级检查

权威校验（需要 BOOT.img）请用 derive_offsets.py。
"""
import argparse
import os
import re
import struct
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
DEFAULT_H = os.path.join(HERE, "..", "lion-port", "src", "targets", "JEF-AN00", "target.h")

# 与本仓库 docs/偏移与校验.md 一致的期望值（来自 kallsyms + 镜像静态数据）
EXPECTED = {
    "ASHMEM_MISC_OFF": 0x3B9E1F8,
    "ASHMEM_MISC_FOPS_OFF": 0x3B9E208,
    "ASHMEM_FOPS_OFF": 0x30D6508,
    "ASHMEM_IOCTL_OFF": 0x10DA2AC,
    "ASHMEM_COMPAT_IOCTL_OFF": 0x10DAE68,
    "ASHMEM_MMAP_OFF": 0x10DAEB4,
    "ASHMEM_OPEN_OFF": 0x10DB0E0,
    "ASHMEM_RELEASE_OFF": 0x10DB170,
    "ASHMEM_SHOW_FDINFO_OFF": 0x10DB2DC,
    "CONFIGFS_READ_ITER_OFF": 0x58A76C,
    "CONFIGFS_BIN_WRITE_ITER_OFF": 0x58B670,
    "COPY_SPLICE_READ_OFF": 0x0,
    "NOOP_LLSEEK_OFF": 0x45F084,
    "INIT_TASK_OFF": 0x36D4740,
    "ROOT_TASK_GROUP_OFF": 0x3D20780,
    "INIT_CRED_OFF": 0x36E45A0,
    "MEMSTART_ADDR_OFF": 0x2820378,
    "MEM_SECTION_OFF": 0x3E95C40,
    "MAX_PFN_OFF": 0x3E95AD0,
    "MEMBLOCK_OFF": 0x3A97348,
    "SECURITY_HOOK_HEADS_OFF": 0x28209F8,
    "TASK_STRUCT_CACHEP_OFF": 0x3D1D9C8,
    "CRED_JAR_SYM_OFF": 0x3D1E6D0,
    "MM_CACHEP_OFF": 0x3D1D9C0,
    "DATA_DUMP_LO": 0x36B3000,
    "DATA_DUMP_HI": 0x445A170,
    "SLAB_CACHES_OFF": 0x3A943D0,
    "CORE_PATTERN_OFF": 0x3AA2B08,
    "RUNQUEUES_OFF": 0x3698800,
    "PER_CPU_OFFSET_OFF": 0x36C35F0,
    "CPU_POSSIBLE_MASK_OFF": 0x36C2E08,
    "PANIC_ON_WARN_OFF": 0x36C2DE4,
    "KMALLOC_CACHES_OFF": 0x28204D0,
    "ANON_PIPE_BUF_OPS_OFF": 0x303C788,
    "SELINUX_ENFORCING_OFF": 0x3EADB88,
    "SELINUX_STATE_OFF": 0x3EADB88,
    "SELINUX_AVC_OFF": 0x3EAC340,
    "AUDIT_INITIALIZED_OFF": 0x3E90640,
    "AUDIT_ENABLED_OFF": 0x3E90644,
    "ASHMEM_IOCTL_JT_OFF": 0x26298C0,
    "ASHMEM_COMPAT_IOCTL_JT_OFF": 0x26298C4,
    "ASHMEM_MMAP_JT_OFF": 0x2623D30,
    "ASHMEM_OPEN_JT_OFF": 0x262A124,
    "ASHMEM_RELEASE_JT_OFF": 0x262A128,
    "ASHMEM_SHOW_FDINFO_JT_OFF": 0x2613DA8,
    "ASHMEM_LLSEEK_JT_OFF": 0x2612F58,
    "CONFIGFS_READ_FILE_JT_OFF": 0x26221B8,
    "CONFIGFS_WRITE_BIN_FILE_JT_OFF": 0x2622568,
    "NOOP_LLSEEK_JT_OFF": 0x2612EF0,
    "SLIDE_NFULNL_LOGGER_OFF": 0x36C8838,
    "SLIDE_LOGGERS_0_1_OFF": 0x36C8768,
    "SLIDE_RANDOM_BOOT_ID_DATA_OFF": 0x3B66EC8,
    "SLIDE_SYSCTL_BOOTID_OFF": 0x3ED29A4,
    "SLIDE_TRACEFS_WORKER_CALLER_OFF": 0x104B24,
    "HKIP_UID_ROOT_BITS_OFF": 0x441B000,
    "HKIP_GID_ROOT_BITS_OFF": 0x441C000,
    "TS_TASKS_OFF": 0x538,
    "TS_PID_OFF": 0x640,
    "TS_TGID_OFF": 0x644,
    "TS_REAL_CRED_OFF": 0x7F8,
    "TS_CRED_OFF": 0x800,
    "TS_COMM_OFF": 0x810,
    "TS_PI_BLOCKED_ON_OFF": 0x900,
    "CRED_UID_OFF": 0x0,
    "CRED_CAP_INHERITABLE_OFF": 0x28,
    "CRED_CAP_PERMITTED_OFF": 0x30,
    "CRED_CAP_EFFECTIVE_OFF": 0x38,
    "CRED_CAP_BSET_OFF": 0x40,
    "CRED_CAP_AMBIENT_OFF": 0x48,
    "CRED_SECURITY_OFF": 0x78,
    "CRED_USER_NS_OFF": 0x88,
    "SELINUX_POLICY_OFF": 0x50,
    "AVC_SLOTS_OFF": 0x8,
    "AVC_ACTIVE_NODES_OFF": 0x180C,
    "CFG_PAGE_OFF": 0x10,
    "CFG_NEEDS_READ_FILL_OFF": 0x40,
    "CFG_BIN_BUFFER_OFF": 0x48,
    "CFG_BIN_BUFFER_SIZE_OFF": 0x50,
    "CFG_CB_MAX_SIZE_OFF": 0x54,
    "FOPS_LLSEEK_OFF": 0x8,
    "FOPS_READ_OFF": 0x10,
    "FOPS_WRITE_OFF": 0x18,
    "FOPS_IOCTL_OFF": 0x50,
    "FOPS_COMPAT_IOCTL_OFF": 0x58,
    "FOPS_MMAP_OFF": 0x60,
    "FOPS_OPEN_OFF": 0x70,
    "FOPS_RELEASE_OFF": 0x80,
    "FOPS_SHOW_FDINFO_OFF": 0xE0,
    "P0_PHYS_OFFSET": 0x0,
    "P0_KERNEL_PHYS_LOAD": 0x80000,
    "VMEMMAP_START": 0xFFFFFFFEFDE00000,
    "KIMAGE_TEXT_BASE": 0xFFFFFFC010000000,
    "SIG_ENFORCE_OFF": 0x3A747D8,
    "MODULES_DISABLED_OFF": 0x3E8FC14,
    "MODULE_BLACKLIST_OFF": 0x3E8FC18,
    "PANIC_ON_OOPS_OFF": 0x36DD0D8,
    "VABITS_ACTUAL_OFF": 0x3D18810,
    "SELINUX_BLOB_SIZES_OFF": 0x2821088,
}

# 只在预处理产物里查的关键常量（能发现「选错 target」）
PREPROCESS_MUST = ["0x03b9e208", "0x03eadb88", "0x03b66ec8", "0x036d4740",
                   "0x0441b000", "0x03ed29a4", "0x03a747d8", "0x03e8fc14",
                   "0x03e8fc18", "0x036dd0d8", "0x03d18810", "0x02821088"]
PREPROCESS_MUST_NOT = ["0x03b02ac8", "0x03e13ac8", "0x03acb880", "0x034947c0",
                       "0x042b0000", "0x03e39cdc", "0x03b03108", "0x03e13ae8",
                       "0x02ed2bd0", "0x00593238", "0x001028e0", "0x001e2944"]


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


def check_target_h(path):
    defs = load_defs(path)
    fails = []
    for k, want in EXPECTED.items():
        got = defs.get(k)
        if got != want:
            fails.append((k, got, want))
    return fails


def check_binary(path):
    data = open(path, "rb").read()
    fails = []
    if data[:4] != b"\x7fELF" or data[4] != 2:
        fails.append("不是 ELF64 文件")
        return fails
    if struct.unpack_from("<H", data, 18)[0] != 0xB7:
        fails.append("不是 AArch64（e_machine != 0xB7）")
    if b"jef_an00_kirin985" not in data:
        fails.append("缺少 BUILD_VARIANT_LABEL 字符串 jef_an00_kirin985*")
    has_exp64 = b"\x7fELF" in data[4:]
    if not has_exp64:
        fails.append("未找到内嵌的 exp64 ELF 载荷")
    if b"cve_miscfops_poison" not in data:
        fails.append("缺少毒化标记逻辑（疑似旧构建或未链接 preload）")
    print(f"  binary {os.path.basename(path)}: {len(data):,} bytes, "
          f"embedded exp64 ELF {'present' if has_exp64 else 'MISSING'}")
    return fails


def find_clang(build_dir):
    cands = []
    for env in ("ANDROID_NDK_HOME", "NDK"):
        ndk = os.environ.get(env)
        if ndk:
            cands.append(os.path.join(ndk, "toolchains", "llvm", "prebuilt"))
    for base in (os.path.expanduser("~/Android/Sdk/ndk"),
                 os.path.expanduser("~/AppData/Local/Android/Sdk/ndk"),
                 os.path.expanduser("~/Library/Android/sdk/ndk")):
        if os.path.isdir(base):
            cands.extend(os.path.join(base, d, "toolchains", "llvm", "prebuilt")
                         for d in os.listdir(base))
    for top in cands:
        if not os.path.isdir(top):
            continue
        for host in os.listdir(top):
            d = os.path.join(top, host, "bin")
            for name in ("aarch64-linux-android26-clang",
                         "aarch64-linux-android26-clang.cmd"):
                p = os.path.join(d, name)
                if os.path.isfile(p):
                    return p
    return None


def check_preprocess(clang, build_dir, target="JEF-AN00"):
    src = os.path.join(build_dir, "src", "targets", target, "fops.c")
    if not os.path.exists(src):
        return [f"找不到 {src}"]
    clang_args = ["--target=aarch64-linux-android26", "-E",
                  "-I" + os.path.join(build_dir, "src"),
                  "-I" + os.path.join(build_dir, "src", "targets", target), src]
    cmd = [clang] + clang_args
    if os.name == "nt":
        low = clang.lower()
        if low.endswith((".cmd", ".bat")):
            cmd = ["cmd.exe", "/c"] + cmd
        else:
            try:
                with open(clang, "rb") as fh:
                    head = fh.read(64)
            except OSError:
                head = b""
            if head.startswith(b"#!"):
                bin_dir = os.path.dirname(clang)
                exe = os.path.join(bin_dir, "clang.exe")
                sysroot = os.path.join(os.path.dirname(bin_dir), "sysroot")
                if os.path.isfile(exe):
                    cmd = [exe, "--sysroot=" + sysroot] + clang_args
    try:
        out = subprocess.run(cmd, capture_output=True, text=True, errors="replace").stdout
    except OSError as e:
        return [f"clang 执行失败: {e}"]
    fails = []
    for v in PREPROCESS_MUST:
        if v not in out:
            fails.append(f"预处理产物里缺少 {v}")
    for v in PREPROCESS_MUST_NOT:
        if v in out:
            fails.append(f"预处理产物里残留旧值 {v}")
    print(f"  preprocess fops.c: must={len(PREPROCESS_MUST)} must_not={len(PREPROCESS_MUST_NOT)}")
    return fails


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--target-h", default=DEFAULT_H)
    ap.add_argument("--binary", action="append", default=[])
    ap.add_argument("--clang", default=None)
    ap.add_argument("--build-dir", default=None)
    ap.add_argument("--target", default="JEF-AN00")
    args = ap.parse_args()

    clang = args.clang
    clang_missing = False
    if args.build_dir and not clang:
        clang = find_clang(args.build_dir)
        if not clang:
            print("  !! 已指定 --build-dir 但找不到 NDK clang（请显式传 --clang）")
            clang_missing = True
    print(f"== target.h: {os.path.relpath(args.target_h)}")
    fails = check_target_h(args.target_h)
    for k, got, want in fails:
        if want is None:
            print(f"  !! {k}")
        else:
            print(f"  !! {k:32s} got {('-' if got is None else hex(got))} want {hex(want)}")
    print(f"  {len(EXPECTED) - len(fails)}/{len(EXPECTED)} 项一致")
    if clang_missing:
        fails.append(("clang not found for --build-dir", None, None))

    if clang and args.build_dir:
        print(f"== 预处理检查 (clang={clang})")
        for f in check_preprocess(clang, args.build_dir, args.target):
            print("  !!", f)
            fails.append((f, None, None))

    for b in args.binary:
        print(f"== binary: {b}")
        for f in check_binary(b):
            print("  !!", f)
            fails.append((f, None, None))

    print()
    if fails:
        print(f"FAILED: {len(fails)} 项")
        return 1
    print("OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
