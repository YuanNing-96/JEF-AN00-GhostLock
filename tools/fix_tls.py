#!/usr/bin/env python3
"""fix_tls.py — 修复 Android Bionic 拒绝的 PT_TLS 对齐
用法: python fix_tls.py <elf>
要求:
  p_align >= 64
  p_vaddr % p_align == 0
  p_offset % p_align == 0
在保持 TLS 数据相对位置的前提下，同时向下对齐 offset/vaddr 到 64，
并扩大 filesz/memsz 覆盖对齐产生的位移。
"""
import struct, sys, os

def fix(path):
    d = bytearray(open(path, 'rb').read())
    if d[:4] != b'\x7fELF':
        print(f"{path}: not ELF"); return False
    is64 = d[4] == 2
    if not is64:
        print(f"{path}: only ELF64 supported"); return False
    e_phoff = struct.unpack_from('<Q', d, 0x20)[0]
    e_phentsize = struct.unpack_from('<H', d, 0x36)[0]
    e_phnum = struct.unpack_from('<H', d, 0x38)[0]
    done = False
    for i in range(e_phnum):
        o = e_phoff + i * e_phentsize
        if struct.unpack_from('<I', d, o)[0] == 7:   # PT_TLS
            po, pv, pp, fs, ms, pa = struct.unpack_from('<QQQQQQ', d, o + 8)
            npo = po & ~0x3f
            npv = pv & ~0x3f
            do = po - npo
            dv = pv - npv
            struct.pack_into('<Q', d, o + 8,  npo)
            struct.pack_into('<Q', d, o + 16, npv)
            struct.pack_into('<Q', d, o + 24, pp & ~0x3f)
            if do or dv:
                struct.pack_into('<Q', d, o + 32, fs + do)
                struct.pack_into('<Q', d, o + 40, ms + dv)
            struct.pack_into('<Q', d, o + 48, 64)     # p_align = 64
            pa2 = struct.unpack_from('<Q', d, o + 48)[0]
            pv2 = struct.unpack_from('<Q', d, o + 16)[0]
            po2 = struct.unpack_from('<Q', d, o + 8)[0]
            if pv2 % pa2 or po2 % pa2:
                print(f"{path}: alignment check failed: "
                      f"off={po2:#x} vaddr={pv2:#x} align={pa2:#x}")
                return False
            print(f"{path}: off={po2:#x} vaddr={pv2:#x} align={pa2:#x} "
                  f"skew_v={pv2 % pa2} skew_o={po2 % pa2}")
            done = True
            break
    if not done:
        print(f"{path}: no PT_TLS found"); return False
    open(path, 'wb').write(d)
    return True

if __name__ == '__main__':
    ok = True
    for p in sys.argv[1:]:
        ok = fix(p) and ok
    sys.exit(0 if ok else 1)
