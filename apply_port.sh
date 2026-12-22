#!/usr/bin/env bash
# =============================================================================
# apply_port.sh —— 把 AN00 target 注入 IonStack-EBG 源码树
#
# 本仓库**自带完整的 target 实现**（从 EBG-AN00 拷来并改好），直接覆盖即可，
# 不像只发头文件的移植包那样还要先复制 EBG-AN00 骨架。
#
# 用法:
#   bash apply_port.sh /path/to/IonStack-EBG [JEF-AN00|OXF-AN00]
#   bash apply_port.sh            # 省略参数则尝试 $PWD/../IonStack-EBG
# =============================================================================
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
T="${2:-JEF-AN00}"
case "$T" in
  JEF-AN00|OXF-AN00) ;;
  *) echo "!! 未知 target: $T（可选: JEF-AN00 / OXF-AN00）" >&2; exit 2 ;;
esac
SRC="$HERE/lion-port/src/targets/$T"

UPSTREAM="${1:-}"
if [ -z "$UPSTREAM" ]; then
  UPSTREAM="$HERE/../IonStack-EBG"
  if [ ! -d "$UPSTREAM/lion-port/src" ]; then
    echo "!! 未指定上游路径，且 $UPSTREAM 不像 IonStack-EBG 源码树"
    echo "   用法: bash apply_port.sh /path/to/IonStack-EBG"
    exit 1
  fi
fi

DPORT="$UPSTREAM/lion-port/src/targets"
[ -d "$DPORT" ] || { echo "!! $DPORT 不存在，不像 IonStack-EBG 源码树"; exit 1; }
[ -d "$SRC" ] || { echo "!! 本仓库缺少 $SRC"; exit 1; }

echo "上游: $UPSTREAM"
echo "移植层: $SRC"

# 1) 完整覆盖 target（本仓库的 OXF-AN00 目录已经是「EBG 实现 + 本机偏移」）
echo "[1/4] 安装 targets/$T 与 src/ghostlock"
mkdir -p "$DPORT/$T"
cp -a "$SRC"/. "$DPORT/$T"/
mkdir -p "$UPSTREAM/lion-port/src/ghostlock"
cp -a "$HERE/lion-port/src/ghostlock"/. "$UPSTREAM/lion-port/src/ghostlock"/

# 2) 钉死 target 选择：src/offset.h 默认值指向 LIO-AL00，
#    虽然 build 脚本会传 -DTARGET_HEADER_NAME，但改这一行更保险。
echo "[2/4] 固定 src/offset.h -> targets/$T/target.h"
cat > "$UPSTREAM/lion-port/src/offset.h" <<EOF
/* Installed by oxf-an00-port apply_port.sh — do not edit. */
#include "targets/$T/target.h"
EOF

# 3) 构建脚本 + 工具
echo "[3/4] 安装 build_oxf_an00.sh / tools/"
cp -f "$HERE/lion-port/build_oxf_an00.sh" "$UPSTREAM/lion-port/build_oxf_an00.sh"
[ -f "$HERE/lion-port/build_jef_an00.sh" ] && \
  cp -f "$HERE/lion-port/build_jef_an00.sh" "$UPSTREAM/lion-port/build_jef_an00.sh"
mkdir -p "$UPSTREAM/tools"
for f in "$HERE"/tools/*; do
  b="$(basename "$f")"
  case "$b" in __pycache__|*.pyc) continue ;; esac
  [ -f "$f" ] && cp -f "$f" "$UPSTREAM/tools/$b"
done

# 4) 复制复现脚本（可选；不覆盖已有文件）
echo "[4/4] 复制 repro/（已存在的文件不覆盖）"
mkdir -p "$UPSTREAM/repro"
for f in "$HERE"/repro/*; do
  b="$(basename "$f")"
  case "$b" in bin|logs|*.bak*) continue ;; esac
  [ -e "$UPSTREAM/repro/$b" ] || cp -a "$f" "$UPSTREAM/repro/$b"
done
[ -f "$HERE/docs/JEF-AN00.md" ] && {
  mkdir -p "$UPSTREAM/docs"
  cp -f "$HERE/docs/JEF-AN00.md" "$UPSTREAM/docs/JEF-AN00.md"
}

VTOOL="$UPSTREAM/tools/verify_offsets.py"
[ "$T" = "JEF-AN00" ] && VTOOL="$UPSTREAM/tools/verify_offsets_jef.py"

cat <<EOF

==== 注入完成 ====

接下来:
  cd "$UPSTREAM/lion-port"
  NDK=/path/to/android-ndk bash build_jef_an00.sh   # 或 TARGET=OXF-AN00 bash build_oxf_an00.sh

产物:
  build/$T/bin/{cve-2026-43499, cve-exp64, hu, ghostlock}
  以及 $UPSTREAM/repro/bin/ 下的同名副本

上机前自检:
  python "$VTOOL" \\
      --target-h "src/targets/$T/target.h" \\
      --binary "build/$T/bin/cve-2026-43499"

权威校验（有 BOOT.img 时）:
  python tools/extract_kallsyms.py BOOT.img -o out/
  python tools/derive_offsets.py --symbols out/symbols.json --raw out/kernel.raw \\
      --target-h lion-port/src/targets/$T/target.h

上机:
  adb push "$UPSTREAM/repro/bin/ghostlock" /data/local/tmp/ghostlock
  adb shell chmod 755 /data/local/tmp/ghostlock
  adb shell /data/local/tmp/ghostlock -c id
  详细步骤与 Magisk live 见 docs/JEF-AN00.md（JEF）或上游 README（OXF）
EOF
