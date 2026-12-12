#!/system/bin/sh
# ghostlock 测试模块 — post-fs-data 阶段
# 目的：证明「软重启 → Magisk 在 post-fs-data 阶段执行模块」这条链是通的。
# 不打印到 stdout（模块阶段看不到输出），统一记到 /data/local/tmp/gl-testmodule/。
D=/data/local/tmp/gl-testmodule
mkdir -p "$D"
chmod 777 "$D" 2>/dev/null
{
  echo "== post-fs-data $(date '+%F %T' 2>/dev/null) =="
  id
  echo "uptime: $(cut -d' ' -f1 /proc/uptime)"
  echo "magisk: ${MAGISKTMP:-/debug_ramdisk}/magisk"
  echo "boot_completed: $(getprop sys.boot_completed)"
} >>"$D/post-fs-data.log"
chmod 666 "$D/post-fs-data.log" 2>/dev/null
exit 0
