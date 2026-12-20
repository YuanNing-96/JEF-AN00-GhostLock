#!/usr/bin/env bash
# =============================================================================
# 构建 Windows 启动器 oxf-an00-onefile.exe
#
# 前置：先跑 lion-port/build_oxf_an00.sh 产出 repro/bin/oxf-an00-onefile。
# 本脚本用 objcopy 把该 Android 单文件转成 .o（导出 _binary_payload_bin_* 符号），
# 再与 launcher.cpp 链接成 exe。运行时释放 onefile 到临时目录，用系统 PATH
# 的 adb 推送到手机并执行四功能（等价 repro/ghostlock.bat）。
#
# 用法（在 windows-launcher/ 目录下）：
#   bash build_launcher.sh
# 产物：windows-launcher/oxf-an00-onefile.exe，并复制到 repro/bin/。
# =============================================================================
set -e
cd "$(dirname "$0")"

ONEFILE="../repro/bin/oxf-an00-onefile"
[ -f "$ONEFILE" ] || { echo "!! 缺少 $ONEFILE，请先构建 onefile"; exit 1; }

CXX=${CXX:-g++}
OBJCOPY=${OBJCOPY:-objcopy}
PY=${PYTHON:-python3}
command -v "$CXX"     >/dev/null 2>&1 || { echo "!! g++ 不在 PATH"; exit 1; }
command -v "$OBJCOPY" >/dev/null 2>&1 || { echo "!! objcopy 不在 PATH"; exit 1; }

# 关键：MSYS 的 cp 会给无扩展名目标自动加 .exe，导致 objcopy 找不到文件。
# 用原生 Python 复制，避免路径转换副作用。
"$PY" -c "import shutil,sys; shutil.copyfile(sys.argv[1], 'payload.bin')" "$ONEFILE"

echo "[1/3] objcopy: onefile -> payload.o"
"$OBJCOPY" -I binary -O pe-x86-64 -B i386:x86-64 \
  --rename-section .data=.rodata,alloc,load,readonly,data,contents \
  payload.bin payload.o \
  || { echo "FAIL objcopy"; exit 1; }

echo "[2/3] g++: 编译 launcher.cpp"
"$CXX" -std=c++17 -O2 -municode -Wall -Wextra \
  -c launcher.cpp -o launcher.o \
  || { echo "FAIL g++ compile"; exit 1; }

echo "[3/3] 链接 exe"
"$CXX" -municode -static -static-libgcc -static-libstdc++ \
  launcher.o payload.o -o oxf-an00-onefile.exe \
  -lkernel32 -luser32 -lshell32 \
  || { echo "FAIL link"; exit 1; }

# 清理中间文件
rm -f launcher.o payload.o payload.bin

# 复制到 repro/bin 与 Android onefile 同目录交付
"$PY" -c "import shutil; shutil.copyfile('oxf-an00-onefile.exe', '../repro/bin/oxf-an00-onefile.exe')"

echo
echo "============ LAUNCHER BUILD OK ============"
ls -lh oxf-an00-onefile.exe ../repro/bin/oxf-an00-onefile.exe
echo
echo "用法: oxf-an00-onefile.exe --help"
