#!/system/bin/sh
# =============================================================================
# ghostlock.sh — OXF-AN00 (HONOR V30 / Kirin 990 5G / 5.10.43) 三模式入口
#
#   boot        0) 状态：本 boot 是否已接管 root / Magisk / 软重启状态
#   功能 1      root shell —— 提权后拿一个 root shell（hu -c / 交互）
#   功能 2      Magisk 接管 root —— live 安装 Magisk 31.1 + 授权 shell + 可选装模块
#   功能 3      软重启（加载模块用）—— 只重启 Android 框架，内核/root 中继/uptime
#                                    不变；模块在 post-fs-data 阶段加载
#
# 用法:
#   sh /data/local/tmp/ghostlock.sh                 交互菜单
#   sh /data/local/tmp/ghostlock.sh 1               功能 1 root shell
#   sh /data/local/tmp/ghostlock.sh 2 [module.zip]  功能 2 Magisk 接管（可带模块 zip）
#   sh /data/local/tmp/ghostlock.sh 3               功能 3 软重启（装模块的前置）
#   sh /data/local/tmp/ghostlock.sh 0               状态
#   sh /data/local/tmp/ghostlock.sh check           环境自检
#
# 依赖:
#   /data/local/tmp/ghostlock             单文件提权入口（必需）
#   /data/local/tmp/magisk-adb/setup.sh   Magisk payload（功能 2 必需）
#
# 环境变量:
#   GHOSTLOCK_BIN  ghostlock 路径（默认 /data/local/tmp/ghostlock）
#   MAGISK_DIR     Magisk payload 目录（默认 /data/local/tmp/magisk-adb）
#   SKIP_WAIT=1    不等 uptime>=120s（危险：实测刚开机就打会 panic）
#   QUIET=1        只写日志不打印
# =============================================================================
set -u

GL="${GHOSTLOCK_BIN:-/data/local/tmp/ghostlock}"
MAGISK_DIR="${MAGISK_DIR:-/data/local/tmp/magisk-adb}"
LOG="${GL_LOG:-/data/local/tmp/ghostlock.sh.log}"
QUIET="${QUIET:-0}"
SHELL_UID="$(id -u 2>/dev/null || echo 2000)"

# ---------------------------------------------------------------- 输出 ------
log() {
  [ "$QUIET" = "1" ] || printf '%s\n' "$*"
  printf '%s\n' "$*" >>"$LOG" 2>/dev/null
}
hr() { log "============================================================"; }
die() { log "[!] $*"; exit 1; }
warn() { log "[!] $*"; }

log ""
hr
log "  ghostlock.sh — OXF-AN00  $(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null)"
log "  (空行、纯注释均会被忽略；日志: $LOG)"
hr

# ---------------------------------------------------------------- 基础 ------
root_up() {
  [ -x "$GL" ] || return 1
  "$GL" --status >/dev/null 2>&1
}

asroot() { [ -x "$GL" ] && "$GL" -c "$1"; }

# run_root "cmd" -> 原文输出并写日志，返回命令退出码
run_root() {
  log "    \$ $1"
  _t="/data/local/tmp/.gl_out.$$"
  "$GL" -c "$1" >"$_t" 2>&1
  _rc=$?
  _o="$(grep -v '^ghostlock: ' "$_t" 2>/dev/null)"
  if [ -n "$_o" ]; then
    printf '%s\n' "$_o" | sed 's/^/    /'
    printf '%s\n' "$_o" | sed 's/^/    /' >>"$LOG" 2>/dev/null
  else
    [ "$_rc" -eq 0 ] && log "    (无输出)"
  fi
  rm -f "$_t"
  return $_rc
}

read_up() { cut -d' ' -f1 /proc/uptime 2>/dev/null | cut -d. -f1; }

# 实测：刚开机 ~25s 就触发会 panic 重启；boot_completed=1 且 uptime>=120 稳定。
wait_boot_settled() {
  [ "${SKIP_WAIT:-0}" = "1" ] && { log "[*] SKIP_WAIT=1，跳过开机稳定等待"; return 0; }
  _n=0
  while [ "$_n" -lt 60 ]; do
    _bc="$(getprop sys.boot_completed 2>/dev/null)"
    _up="$(read_up)"
    case "${_up:-}" in ''|*[!0-9]*) _up=0 ;; esac
    if [ "$_bc" = "1" ] && [ "$_up" -ge 120 ]; then
      [ "$_n" -gt 0 ] && log "[*] 系统已稳定（uptime=${_up}s）"
      return 0
    fi
    [ "$_n" -eq 0 ] && log "[*] 等系统稳定（boot_completed=$_bc uptime=${_up}s，目标 >=120s）..."
    _n=$((_n + 1))
    sleep 5
  done
  warn "等待超时，继续尝试"
  return 0
}

ensure_root() {
  if root_up; then
    log "[+] root 中继已在（@wlz_hu_v3）"
    return 0
  fi
  [ -x "$GL" ] || die "找不到 $GL：先 adb push ghostlock /data/local/tmp/ && chmod 755"
  if [ "${SKIP_WAIT:-0}" != "1" ]; then
    wait_boot_settled
    # 本 boot 被上一轮污染时，等多久都没用 —— 先确认不是这种情况
    if [ -e /data/local/tmp/.cve_miscfops_poison ]; then
      warn "检测到污染标记 /data/local/tmp/.cve_miscfops_poison（上一轮 CFI 失败）"
      warn "本 boot 已不可再打，必须重启：adb reboot 后再运行本脚本"
      exit 3
    fi
  fi
  log "[*] 提权中（约 15-40 秒：KASLR → CFI → cred 替换 → hvc3 permissive）..."
  if ! "$GL" --exploit-only >>"$LOG" 2>&1; then
    warn "提权失败，完整日志见 $LOG"
    die "本轮失败；如提示已污染请重启后再试"
  fi
  root_up || die "exploit 返回成功但中继没起来"
  log "[+] root 中继就绪"
}

magisktmp() {
  for d in /debug_ramdisk /sbin; do
    [ -x "$d/magisk" ] && { printf '%s' "$d"; return 0; }
  done
  return 1
}

magisk_ver() {
  root_up || return 1
  _m="$(magisktmp)" || return 1
  asroot "$_m/magisk -v 2>/dev/null" | head -1
}

zygote_pids() { pidof zygote64 zygote 2>/dev/null; }

# ---------------------------------------------------------------- 状态 ------
status() {
  log ""
  log "---------- 状态 ----------"
  printf '  %-14s ' "root 中继"; if root_up; then printf 'UP (@wlz_hu_v3)\n'; else printf 'DOWN\n'; fi
  printf '  %-14s %s\n' "SELinux" "$(getenforce 2>/dev/null || echo '?')"
  printf '  %-14s %s\n' "内核" "$(uname -r 2>/dev/null)"
  printf '  %-14s %s s (软重启不会归零)\n' "uptime" "$(read_up)"
  _v="$(magisk_ver 2>/dev/null)"
  if [ -n "${_v:-}" ]; then
    printf '  %-14s %s / magiskd %s\n' "Magisk" "$_v" \
      "$(root_up && pidof magiskd >/dev/null 2>&1 && echo 运行中 || echo 未运行)"
  else
    printf '  %-14s 未接管\n' "Magisk"
  fi
  printf '  %-14s %s\n' "zygote" "$(zygote_pids | tr '\n' ' ')"
  _n=0
  for d in /data/adb/modules/*/; do
    [ -d "$d" ] || continue
    case "$(basename "$d")" in .core|lost+found) continue ;; esac
    _n=$((_n+1))
  done
  printf '  %-14s %s 个（/data/adb/modules）\n' "已装模块" "$_n"
  if [ -d /data/adb/modules_update ] && [ -n "$(ls -A /data/adb/modules_update 2>/dev/null)" ]; then
    printf '  %-14s %s（待软重启生效）\n' "待生效" "$(ls /data/adb/modules_update 2>/dev/null | tr '\n' ' ')"
  fi
  printf '  %-14s %s\n' "permissive" \
    "$([ -n "$_v" ] && asroot 'mount -t tmpfs none /data/local/tmp/.glm 2>/dev/null && echo YES && umount /data/local/tmp/.glm' 2>/dev/null | grep -q YES && echo '有效（mount 通过）' || echo '未验证/失效')"
  log ""
}

# ---------------------------------------------------------------- 自检 ------
selfcheck() {
  log ""
  log "---------- 环境自检 ----------"
  _bad=0
  ck() { # ck <名字> <命令...>
    _n=$1; shift
    if "$@" >/dev/null 2>&1; then log "  [ok]   $_n"; else log "  [FAIL] $_n"; _bad=$((_bad+1)); fi
  }
  ck "ghostlock 存在且可执行 ($GL)" test -x "$GL"
  ck "Magisk payload ($MAGISK_DIR/setup.sh)" test -f "$MAGISK_DIR/setup.sh"
  ck "busybox ($MAGISK_DIR/busybox)" test -x "$MAGISK_DIR/busybox"
  ck "magisk   ($MAGISK_DIR/magisk)" test -f "$MAGISK_DIR/magisk"
  ck "magiskboot/magiskinit" test -f "$MAGISK_DIR/magiskboot"
  ck "设备型号 OXF-AN00/HWOXF" sh -c '[ "$(getprop ro.product.device)" = "HWOXF" ] || [ "$(getprop ro.product.model)" = "OXF-AN00" ]'
  ck "内核 5.10.43" sh -c 'uname -r | grep -q "^5\.10\.43"'
  ck "adb shell 身份 shell(2000)" sh -c '[ "$(id -u)" = "2000" ]'
  [ "$_bad" -eq 0 ] && log "  全部通过" || warn "$_bad 项未通过"
  log ""
}

# ---------------------------------------------------------------- 功能 1 ----
mode_shell() {
  ensure_root || exit 1
  if [ -t 0 ]; then
    log "[*] 进入 root shell（exit 或 Ctrl-D 退出）"
    exec "$GL"
  fi
  log ""
  log "[*] 当前不是交互终端。提权已完成，可以："
  log "      · adb shell -tt sh /data/local/tmp/ghostlock.sh 1   拿交互 root shell"
  log "      · adb shell '$GL -c \"<命令>\"'                     以 root 执行单条命令"
  log "      · adb shell '$GL -f <脚本>'                        以 root 执行脚本"
  log ""
}

# ---------------------------------------------------------------- 功能 2 ----
mode_magisk() {
  _zips="$*"
  ensure_root || exit 1

  printf '设备5分钟内黑屏且电源键无反应为正常现象，\n'
  printf '请耐心等待，不要强制关机或重启，一段时间后\n'
  printf '短按电源键就会亮屏。\n'

  log "[*] 检查 Magisk payload"
  [ -f "$MAGISK_DIR/setup.sh" ] || die "缺少 $MAGISK_DIR/setup.sh（把 IonStack-EBG/repro/payload 推到该目录）"

  _cur="$(magisk_ver 2>/dev/null)"
  _up_before="$(read_up)"
  if [ -n "${_cur:-}" ]; then
    log "[*] 本 boot 已接管过（$_cur），live 重装"
  fi
  log "[*] 执行 live 安装（会停/起 zygote，屏幕会闪一下，约 30-90 秒）"
  if ! run_root "sh $MAGISK_DIR/setup.sh up ${_zips:-}" >>"$LOG" 2>&1; then
    log "    (setup.sh 返回非 0，继续验证结果)"
  fi
  asroot "sh $MAGISK_DIR/setup.sh up ${_zips:-}" 2>/dev/null | sed 's/^/    /' | tail -20

  log "[*] 授权当前 shell（uid=$SHELL_UID）"
  run_root "$(magisktmp)/magisk --sqlite \"INSERT OR REPLACE INTO policies (uid,policy,until,logging,notification) VALUES($SHELL_UID,2,0,1,1)\"" >/dev/null 2>&1 \
    || warn "写授权表失败（su 可能仍提示 Permission denied）"

  log ""
  log "[*] 验证"
  _v="$(magisk_ver 2>/dev/null)"
  if [ -n "${_v:-}" ] && printf '%s' "$_v" | grep -q MAGISK; then
    log "    magisk -v : $_v"
  else
    warn "magisk 未就绪（$(magisk_ver 2>/dev/null)）"
    return 1
  fi
  if root_up && pidof magiskd >/dev/null 2>&1; then log "    magiskd   : 运行中"; else warn "magiskd 未运行"; fi
  asroot "su -c id" 2>/dev/null | head -1 | grep -q 'uid=0' && log "    su -c id  : uid=0(root)" || warn "su -c id 未返回 uid=0"
  _up_after="$(read_up)"
  if [ -n "${_up_before:-}" ] && [ -n "${_up_after:-}" ] && [ "$_up_after" -ge "$_up_before" ]; then
    log "    uptime    : ${_up_before}s -> ${_up_after}s（内核没重启，root 中继仍在）"
  fi
  root_up && log "    中继      : 仍在（Magisk 与 hu 通道可共存）" || warn "中继在 Magisk 安装后消失了"

  if [ -n "$_zips" ]; then
    log ""
    log "[!] 已指定模块 zip：它们会先进 /data/adb/modules_update"
    log "    需要功能 3 软重启后才会真正生效：sh $0 3"
  fi
  log ""
}

# ---------------------------------------------------------------- 功能 3 ----
# 软重启：只重启 Android 框架（zygote + system_server + 所有应用），
# 内核、root 中继、Magisk 的 live 挂载、uptime 都不变。
# 这样 Magisk 会把 modules_update 提升为 modules，并在 post-fs-data 阶段
# 执行模块脚本（Zygisk Next 的 zygiskd、LSPosed 等），zygote 重启时注入生效。
soft_reboot() {
  ensure_root || exit 1
  _up0="$(read_up)"
  log ""
  log "---------- 软重启（只重启框架，内核不重启） ----------"
  log "    重启前 uptime=${_up0}s"

  _m="$(magisktmp 2>/dev/null || true)"
  _mods_before=0
  for d in /data/adb/modules_update/*/; do [ -d "$d" ] && _mods_before=$((_mods_before+1)); done
  [ "$_mods_before" -gt 0 ] && log "    检测到 $_mods_before 个待生效模块（modules_update）"

  log "[1/5] 停止 zygote（stop）"
  run_root "stop" >/dev/null
  _n=0
  while [ "$_n" -lt 30 ] && [ -n "$(zygote_pids)" ]; do sleep 1; _n=$((_n+1)); done
  log "    zygote: ${_n}s 后 $( [ -n "$(zygote_pids)" ] && echo '仍在运行（继续）' || echo 已停止 )"

  log "[2/5] 让 magiskd 走 post-fs-data（处理 modules_update）"
  if [ -n "${_m:-}" ]; then
    run_root "$_m/magisk --post-fs-data" 2>&1 | tail -5
  else
    warn "找不到 magisktmp/magisk，跳过"
  fi

  log "[3/5] 启动框架（start）"
  run_root "start" >/dev/null
  _n=0
  while [ "$_n" -lt 60 ]; do
    [ -n "$(zygote_pids)" ] && break
    sleep 1; _n=$((_n+1))
  done
  [ -n "$(zygote_pids)" ] && log "    zygote 已重启（${_n}s）" || warn "zygote 60 秒内没起来"

  log "[4/5] 等服务（service）/开机完成（boot-complete）"
  [ -n "${_m:-}" ] && { run_root "$_m/magisk --service" >/dev/null 2>&1; sleep 2; run_root "$_m/magisk --boot-complete" >/dev/null 2>&1; }

  log "[5/5] 验证"
  _up1="$(read_up)"
  if [ -n "${_up1:-}" ] && [ -n "${_up0:-}" ] && [ "$_up1" -ge "$_up0" ]; then
    log "    uptime: ${_up0}s -> ${_up1}s  ✓ 是软重启（内核没重启）"
  else
    warn "uptime 归零/异常：可能发生了硬重启（${_up0}s -> ${_up1}s）"
  fi
  root_up && log "    root 中继: 仍在（软重启不影响）" || warn "root 中继消失（硬重启？）—— 需要重新执行功能 1"
  _v="$(magisk_ver 2>/dev/null)"
  [ -n "${_v:-}" ] && log "    Magisk: $_v / magiskd $(pidof magiskd >/dev/null 2>&1 && echo 运行中 || echo 未运行)" || warn "Magisk 未接管"

  _n=0
  for d in /data/adb/modules/*/; do
    [ -d "$d" ] || continue
    case "$(basename "$d")" in .core|lost+found) continue ;; esac
    _n=$((_n+1))
  done
  log "    已生效模块: $_n 个"
  # 注意：这些检查必须用单引号，$_zz/$_zg 是设备端 shell 展开的变量
  if [ -n "$(zygote_pids)" ]; then
    _zline="$(asroot 'zz=$(pidof zygote64); if [ -n "$zz" ]; then grep -ci zygisk /proc/$zz/maps 2>/dev/null | head -1; else echo 0; fi' 2>/dev/null | tr -d "\r" | tail -1)"
    case "${_zline:-}" in ''|*[!0-9]*) _zline=0 ;; esac
    if [ "$_zline" -gt 0 ]; then
      log "    Zygisk 注入: zygote64 maps 里 $_zline 段 libzygisk/zygisk"
    else
      log "    Zygisk 注入: 0 段（未装 Zygisk Next 或未在 post-fs-data 起 zygiskd）"
    fi
  fi
  _ls="$(asroot 'ps -A | grep -w lspd | head -1' 2>/dev/null | tr -d "\r")"
  if [ -n "${_ls:-}" ]; then
    log "    LSPosed: $_ls"
  else
    log "    LSPosed: 未运行（未装或模块未启用）"
  fi
  log ""
  log "    提示：如果 zygote 没起来，用  adb shell '$GL -c start'  手动拉起"
  log ""
}

# ---------------------------------------------------------------- 菜单 ------
usage() {
  cat <<EOF
ghostlock.sh — OXF-AN00 三模式入口

  sh $0            交互菜单
  sh $0 0          状态
  sh $0 1          功能 1：root shell
  sh $0 2 [zip]    功能 2：Magisk 接管 root（可带模块 zip）
  sh $0 3          功能 3：软重启（加载模块）
  sh $0 check      环境自检

环境变量:
  GHOSTLOCK_BIN   默认 /data/local/tmp/ghostlock
  MAGISK_DIR      默认 /data/local/tmp/magisk-adb
  SKIP_WAIT=1     不等 uptime>=120s（危险）
  QUIET=1         只写日志
EOF
}

menu() {
  while :; do
    printf '\n======== ghostlock.sh / OXF-AN00 ========\n'
    printf '  1) root shell\n'
    printf '  2) Magisk 接管 root（如果 3 失败可以尝试重装 live）\n'
    printf '  3) 软重启（加载模块）\n'
    printf '  0) 状态\n'
    printf '  c) 环境自检\n'
    printf '  q) 退出\n'
    printf '选择: '
    if ! read -r c; then exit 0; fi
    case "$c" in
      1) mode_shell ;;
      2) mode_magisk ;;
      3) soft_reboot ;;
      0) status ;;
      c|C) selfcheck ;;
      q|Q|exit) exit 0 ;;
      *) printf '无效选择\n' ;;
    esac
  done
}

case "${1:-}" in
  ""|menu) if [ -t 0 ]; then menu; else usage; exit 2; fi ;;
  0|status) status ;;
  1|shell|root) mode_shell ;;
  2|magisk) shift; mode_magisk "$@" ;;
  3|reboot|soft) soft_reboot ;;
  check|selfcheck) selfcheck ;;
  -h|--help|help) usage ;;
  *) usage; exit 2 ;;
esac
exit 0
