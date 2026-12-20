#!/usr/bin/env bash
# =============================================================================
# OXF-AN00 (HONOR V30 / Kirin 990 4G / Linux 5.10.43) 构建脚本
#
# 从上游 IonStack-EBG 的源码树编译出本机型的 exploit 三件套。
# 用法（在 IonStack-EBG 源码树的 lion-port/ 目录下）：
#
#   NDK=/path/to/android-ndk bash build_oxf_an00.sh
#
# 前置：先跑本仓库的 ../apply_port.sh <upstream> 注入 OXF-AN00 偏移表，
#       或直接把 targets/OXF-AN00 拷进上游源码树。
# 产物：build/OXF-AN00/bin/{cve-2026-43499, cve-exp64, hu}
#       同时复制到 ../repro/bin/
# =============================================================================
set -e
cd "$(dirname "$0")"
# Windows/MSYS：阻止 -Wl,--dynamic-linker 里的 /system/... 被转成 Windows 路径
export MSYS_NO_PATHCONV=1
export MSYS2_ARG_CONV_EXCL='*'

NDK="${NDK:-${ANDROID_NDK_HOME:-}}"
if [ -z "${NDK}" ] || [ ! -d "${NDK}" ]; then
  for c in "$HOME"/Android/Sdk/ndk/* "$HOME"/AppData/Local/Android/Sdk/ndk/* \
           /opt/android-ndk* /c/android-ndk*; do
    [ -d "$c" ] && NDK="$c" && break
  done
fi
[ -d "${NDK:-}" ] || { echo "!! NDK not found: export NDK=/path/to/android-ndk"; exit 1; }
echo "NDK=$NDK"

PY=""
for c in "${PYTHON:-}" python3 python; do
  [ -n "$c" ] || continue
  if "$c" -c 'import sys; sys.exit(0 if sys.version_info[0] == 3 else 1)' >/dev/null 2>&1; then
    PY="$c"
    break
  fi
done
[ -n "$PY" ] || { echo "!! python3 not found: export PYTHON=/path/to/python3"; exit 1; }

case "$(uname -s)" in
  MINGW*|MSYS*|CYGWIN*) HOST=windows-x86_64; WIN=1 ;;
  Darwin*)              HOST=darwin-x86_64;  WIN=0 ;;
  *)                    HOST=linux-x86_64;   WIN=0 ;;
esac
TC="$NDK/toolchains/llvm/prebuilt/$HOST"
SR="$TC/sysroot"
[ -d "$SR" ] || { echo "!! sysroot not found: $SR"; exit 1; }

# Windows 下 .cmd wrapper 在受限 shell 里会触发 "unable to make temporary
# file: Permission denied"；直接用 clang.exe --target=... 等价且更稳。
# 同时把 clang 的临时目录钉到项目内的 build/tmp（系统 TEMP 可能被沙箱拦截）。
if [ "${WIN:-0}" = 1 ]; then
  CC="$TC/bin/clang.exe"
  TARGET_ARG="--target=aarch64-linux-android26"
  mkdir -p build/tmp
  TMPWIN="$(pwd -W 2>/dev/null || pwd)/build/tmp"
  TMPWIN="$(printf '%s' "$TMPWIN" | sed 's#/#\\#g')"
  export TMP="$TMPWIN" TEMP="$TMPWIN" TMPDIR="$TMPWIN"
else
  CC="$TC/bin/aarch64-linux-android26-clang"
  TARGET_ARG=""
fi
[ -x "$CC" ] || CC="$TC/bin/clang"
CLANG_BIN="$CC"          # 纯路径，给 verify_offsets.py --clang 用（它自己加 --target）
CC="$CC $TARGET_ARG"     # 完整编译命令

T=${TARGET:-OXF-AN00}
OUT="build/$T/bin"
mkdir -p "$OUT" build/embed

# TARGET_HEADER_NAME 让 src/offset.h（以及 vmemmap.c 那条路径）解析到本机型
# target.h；targets/$T/offset.h（同目录优先）再钉死一次。
COMMON="-O2 -g0 -Isrc -Isrc/targets/$T -DTARGET_HEADER_NAME=\"targets/$T/target.h\" \
 -Wno-unused-parameter -Wno-sign-compare -Wno-unused-function -Wformat=2 \
 -Wno-format-nonliteral -Werror=return-type -fuse-ld=lld \
 -L$SR/usr/lib/aarch64-linux-android/26 -L$SR/usr/lib/aarch64-linux-android"

# ---- tools/fix_tls.py 定位 ----
FIXTLS=""
for c in ../tools/fix_tls.py "$(dirname "$0")/../tools/fix_tls.py" tools/fix_tls.py; do
  [ -f "$c" ] && FIXTLS="$c" && break
done

echo "[1/5] exp64 (static, $T)"
$CC $COMMON -fno-pie -pthread \
  "src/targets/$T/exp64/main.c" "src/targets/$T/exp64/stack.c" \
  -static -Wl,--strip-all -o build/embed/cve_exp64_arm64 2> build/exp64.log \
  || { echo FAIL exp64; tail -30 build/exp64.log; exit 1; }

echo "[2/5] fix_tls (PT_TLS align -> 64)"
if [ -n "$FIXTLS" ]; then
  echo "       using $FIXTLS"
  "$PY" "$FIXTLS" build/embed/cve_exp64_arm64 \
    || { echo "!! fix_tls failed (python3 required)"; exit 1; }
else
  echo "  !! tools/fix_tls.py not found -- exp64 will be REJECTED by Bionic"
  echo "     copy tools/fix_tls.py next to lion-port/, then re-run"
  exit 1
fi

echo "[3/5] hu (PIE)"
$CC $COMMON -fPIE -pie "src/targets/$T/hu.c" \
  -Wl,--dynamic-linker=/system/bin/linker64 -Wl,--strip-debug \
  -o build/embed/hu_arm64 2> build/hu.log \
  || { echo FAIL hu; tail -30 build/hu.log; exit 1; }

echo "[4/5] preload -> $OUT/cve-2026-43499"
# 注意：exp64_blob.S 用 .incbin 把 build/embed/cve_exp64_arm64 整个塞进来，
# 所以必须在 fix_tls 之后才链接 .so（否则内嵌的是未修正 TLS 的旧副本）。
$CC $COMMON -fPIC \
  "src/targets/$T/main.c" "src/targets/$T/util.c" "src/targets/$T/slide.c" \
  "src/targets/$T/fops.c" "src/targets/$T/relay.c" "src/targets/$T/hvc_rw.c" \
  "src/targets/$T/selinux_spoof.c" src/vmemmap.c "src/targets/$T/api.c" \
  "src/targets/$T/exp64_blob.S" "src/targets/$T/hu_blob.S" "src/targets/$T/root.c" \
  "src/targets/$T/preload.c" -shared -o "$OUT/cve-2026-43499" -pthread -ldl \
  -Wl,--strip-debug 2> build/preload.log \
  || { echo FAIL preload; tail -40 build/preload.log; exit 1; }

cp -f build/embed/cve_exp64_arm64 "$OUT/cve-exp64"
cp -f build/embed/hu_arm64 "$OUT/hu"

# ---- [5/5] ghostlock-core：提权核心（内嵌 .so + hu）----
echo "[5/5] ghostlock-core (static, 提权核心，供 onefile 内嵌)"
cp -f "$OUT/cve-2026-43499" build/embed/ghostlock_cve.so
cp -f build/embed/hu_arm64  build/embed/ghostlock_hu
$CC $COMMON -fno-pie -pthread \
  src/ghostlock/ghostlock.c src/ghostlock/ghostlock_blob.S \
  -static -Wl,--strip-all -o build/embed/ghostlock_core 2> build/ghostlock.log \
  || { echo FAIL ghostlock-core; tail -30 build/ghostlock.log; exit 1; }

# ---- [6/6] oxf-an00-onefile：自解压总入口（最终唯一交付）----
echo "[6/6] oxf-an00-onefile (自解压 + 多模式分发)"
STAGE=build/onefile_staging
rm -rf "$STAGE"
mkdir -p "$STAGE/.ghostlock-bundle" "$STAGE/magisk-adb/assets"
cp -f build/embed/ghostlock_core "$STAGE/.ghostlock-bundle/ghostlock"
cp -f ../repro/ghostlock.sh      "$STAGE/.ghostlock-bundle/ghostlock.sh"
cp -f ../repro/payload/magisk-43499-device.sh "$STAGE/magisk-adb/setup.sh"
cp -f ../repro/payload/grant.sh             "$STAGE/magisk-adb/grant.sh"
for f in busybox magisk magisk32 magiskboot magiskinit magiskpolicy; do
  cp -f "../repro/magisk-payload/arm64-v8a/$f" "$STAGE/magisk-adb/$f"
done
for f in addon.d.sh app_functions.sh boot_patch.sh module_installer.sh uninstaller.sh util_functions.sh; do
  cp -f "../repro/magisk-payload/assets/$f" "$STAGE/magisk-adb/assets/$f"
done

# 生成 .incbin 汇编与 manifest（绝对路径，正斜杠）
STAGE_ABS="$(cd "$STAGE" && { pwd -W 2>/dev/null || pwd; })"
"$PY" ../tools/pack_onefile.py "$STAGE_ABS" \
  build/onefile_blob.S src/ghostlock/onefile_manifest.h \
  || { echo FAIL pack_onefile; exit 1; }

$CC $COMMON -fno-pie -pthread -Isrc/ghostlock \
  src/ghostlock/onefile.c build/onefile_blob.S \
  -static -Wl,--strip-all -o "$OUT/oxf-an00-onefile" 2> build/onefile.log \
  || { echo FAIL onefile; tail -30 build/onefile.log; exit 1; }

# 最终交付：repro/bin 只放一个 oxf-an00-onefile。中间产物留在 build/。
RB="$(cd .. && pwd)/repro/bin"
mkdir -p "$RB"
cp -f "$OUT/oxf-an00-onefile" "$RB/oxf-an00-onefile"
# 保留独立四件套到 build 便于调试/降级，不再进入 repro/bin
cp -f "$OUT/cve-2026-43499" "$OUT/cve-exp64" "$OUT/hu" build/embed/ 2>/dev/null || true
# 清理旧版 repro/bin 里可能残留的多文件
rm -f "$RB/cve-2026-43499" "$RB/cve-exp64" "$RB/hu" "$RB/ghostlock"

echo
echo "============ BUILD OK ($T) ============"
ls -l "$OUT"
echo
echo "repro/bin/:"
ls -l "$RB"
echo
# Windows 下 Python 是原生程序，不能直接吃 MSYS 路径
CC_PY="$CLANG_BIN"
if command -v cygpath >/dev/null 2>&1; then
  CC_PY="$(cygpath -m "$CLANG_BIN")"
fi
echo "自检（推荐）:"
echo "  $PY ../tools/verify_offsets.py --target-h src/targets/$T/target.h \\"
echo "      --clang \"$CC_PY\" --build-dir . --binary \"$OUT/cve-2026-43499\" --binary \"build/embed/ghostlock_core\""
echo "  $PY ../tools/check_onefile.py ../repro/bin/oxf-an00-onefile $STAGE"
echo "注意：exp64 已 .incbin 进 cve-2026-43499，改 exp64 后必须重跑本脚本。"
echo
if [ -f ../tools/check_onefile.py ]; then
  echo "[verify] onefile 内嵌资源一致性:"
  # 原生 Windows Python 不认 MSYS 路径，转 Windows 形式
  CHECK_GL="$RB/oxf-an00-onefile"; CHECK_STG="$STAGE"
  if command -v cygpath >/dev/null 2>&1; then
    CHECK_GL="$(cygpath -m "$CHECK_GL")"; CHECK_STG="$(cygpath -m "$CHECK_STG")"
  fi
  "$PY" ../tools/check_onefile.py "$CHECK_GL" "$CHECK_STG" || exit 1
fi
if [ -f ../tools/verify_offsets.py ]; then
  echo "[verify] 偏移/预处理/二进制自检:"
  "$PY" ../tools/verify_offsets.py --target-h "src/targets/$T/target.h" \
    --clang "$CC_PY" --build-dir . \
    --binary "$OUT/cve-2026-43499" --binary "build/embed/ghostlock_core" || exit 1
fi
if command -v sha256sum >/dev/null 2>&1; then
  echo "[sha256]"
  (cd "$RB" && sha256sum oxf-an00-onefile | tee SHA256SUMS)
fi
