#!/system/bin/sh
# ghostlock 测试模块 — service 阶段（zygote 起来之后）
D=/data/local/tmp/gl-testmodule
mkdir -p "$D"
chmod 777 "$D" 2>/dev/null
{
  echo "== service $(date '+%F %T' 2>/dev/null) =="
  id
  echo "uptime: $(cut -d' ' -f1 /proc/uptime)"
  echo "zygote: $(pidof zygote64 zygote 2>/dev/null | tr '\n' ' ')"
} >>"$D/service.log"
chmod 666 "$D/service.log" 2>/dev/null
exit 0
