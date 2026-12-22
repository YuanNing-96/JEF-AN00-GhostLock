#!/system/bin/sh
# =============================================================================
# ghostlock.sh — JEF-AN00 / OXF-AN00 (AN00 / 5.10.43) 多模式入口
#
#   boot        0) 状态：本 boot 是否已接管 root / Magisk / 模块状态
#   功能 1      root shell —— 提权后拿一个 root shell（hu -c / 交互）
#   功能 2      Magisk 接管 root —— live 安装 Magisk 31.1 + 授权 shell + 可选装模块
#   功能 3      软重启 —— 只重启 Android 框架，内核/root 中继/uptime 不变
#   功能 4      启动已安装模块 —— 在 Magisk Manager 装了模块（通常未启动）后，
#                                重新初始化 Magisk 并走 post-fs-data → zygote →
#                                service → boot-complete，让模块脚本/Zygisk 生效
#
# 用法:
#   sh /data/local/tmp/ghostlock.sh                 交互菜单
#   sh /data/local/tmp/ghostlock.sh 1               功能 1 root shell
#   sh /data/local/tmp/ghostlock.sh 2 [module.zip]  功能 2 Magisk 接管（可带模块 zip）
#   sh /data/local/tmp/ghostlock.sh 3               功能 3 软重启
#   sh /data/local/tmp/ghostlock.sh 4               功能 4 启动已安装模块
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
#   SKIP_WAIT=1    不打印开机未稳定的警告（仍然直接提权）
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
out() { # 与 log 相同，但始终打印（状态页用）
  printf '%s\n' "$*"
  printf '%s\n' "$*" >>"$LOG" 2>/dev/null
}
hr() { log "============================================================"; }
die() { log "[!] $*"; exit 1; }
warn() { log "[!] $*"; }

log ""
hr
log "  ghostlock.sh — AN00 (JEF/OXF)  $(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null)"
log "  (空行、纯注释均会被忽略；日志: $LOG)"
hr

# ---------------------------------------------------------------- 基础 ------
root_up() {
  [ -x "$GL" ] || return 1
  "$GL" --status >/dev/null 2>&1
}

asroot() { [ -x "$GL" ] && "$GL" -c "$1" 2>/dev/null; }

# run_root "cmd" -> 原文输出并写日志，返回命令退出码
run_root() {
  log "    \$ $1"
  local _t="/data/local/tmp/.gl_out.$$" _rc _o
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

# 与 preload.c 的 poison_same_boot() 一致：只有 boot_id 相同才拦截，
# 上一个 boot 留下的标记在重启后自动失效。
poison_same_boot() {
  [ -f /data/local/tmp/.cve_miscfops_poison ] || return 1
  _cur="$(cat /proc/sys/kernel/random/boot_id 2>/dev/null)"
  _saved="$(cat /data/local/tmp/.cve_miscfops_poison 2>/dev/null)"
  [ -n "$_cur" ] && [ "$_cur" = "$_saved" ]
}

shquote() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }

# 实测：刚开机 ~25s 就触发会 panic 重启；boot_completed=1 且 uptime>=120 稳定。
# 现在不等待：无论开机多久都直接提权，未稳定时只打印警告。
warn_boot_settled() {
  [ "${SKIP_WAIT:-0}" = "1" ] && return 0
  _bc="$(getprop sys.boot_completed 2>/dev/null)"
  _up="$(read_up)"
  case "${_up:-}" in ''|*[!0-9]*) _up=0 ;; esac
  if [ "$_bc" = "1" ] && [ "$_up" -ge 120 ]; then
    return 0
  fi
  warn "警告：系统可能尚未稳定（boot_completed=${_bc:-?} uptime=${_up}s，建议 >=120s）；仍直接提权，刚开机就触发可能 panic 重启"
  return 0
}

ensure_root() {
  if root_up; then
    log "[+] root 中继已在（@wlz_hu_v3）"
    return 0
  fi
  [ -x "$GL" ] || die "找不到 $GL：先 adb push ghostlock /data/local/tmp/ && chmod 755"
  if poison_same_boot; then
    warn "检测到本 boot 的污染标记 /data/local/tmp/.cve_miscfops_poison（上一轮 CFI 失败）"
    warn "本 boot 已不可再打，必须重启：adb reboot 后再运行本脚本"
    exit 3
  fi
  warn_boot_settled
  log "[*] 提权中（约 15-40 秒：KASLR → CFI → cred 替换 → hvc3 permissive）..."
  # 输出 ghostlock 二进制提权时打印的全部信息（同时写入日志）
  local _gt="/data/local/tmp/.gl_root.$$" _grc _line
  "$GL" --exploit-only >"$_gt" 2>&1
  _grc=$?
  if [ -s "$_gt" ]; then
    while IFS= read -r _line || [ -n "$_line" ]; do
      log "    $_line"
    done <"$_gt"
  fi
  rm -f "$_gt"
  if [ "$_grc" -ne 0 ]; then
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
  local _up _v _mods _pend _z
  log ""
  log "---------- 状态 ----------"
  root_up && _up=1 || _up=0
  if [ "$_up" = 1 ]; then out "  root 中继      UP (@wlz_hu_v3)"; else out "  root 中继      DOWN"; fi
  out "  内核           $(uname -r 2>/dev/null)"
  out "  uptime         $(read_up) s (软重启不会归零)"
  _v="$(magisk_ver 2>/dev/null)"
  if [ -n "${_v:-}" ]; then
    out "  Magisk         $_v / magiskd $([ "$_up" = 1 ] && pidof magiskd >/dev/null 2>&1 && echo 运行中 || echo 未运行)"
  else
    out "  Magisk         未接管"
  fi
  out "  zygote         $(zygote_pids | tr '\n' ' ')"
  if [ "$_up" = 1 ]; then
    _mods="$(asroot 'for d in /data/adb/modules/*/; do [ -d "$d" ] || continue; id=$(basename "$d"); [ "$id" = ".core" ] && continue; st=启用; [ -e "$d/disable" ] && st=禁用; [ -e "$d/update" ] && st=待更新; printf "%s(%s) " "$id" "$st"; done' 2>/dev/null | tr -d "\r")"
    out "  已装模块       ${_mods:-（无）}"
    _pend="$(asroot 'ls /data/adb/modules_update 2>/dev/null | tr "\n" " "' 2>/dev/null | tr -d "\r")"
    [ -n "${_pend:-}" ] && out "  待生效         $_pend（待功能 4 启动）"
    _z="$(asroot 'for z in $(pidof zygote64 zygote 2>/dev/null); do printf "%s:%s " "$z" "$(grep -ci zygisk /proc/$z/maps 2>/dev/null)"; done' 2>/dev/null | tr -d "\r")"
    out "  Zygisk 注入    ${_z:-（zygote 未运行）}"
    if asroot 'pidof lspd >/dev/null 2>&1'; then
      out "  LSPosed        运行中 (lspd)"
    else
      out "  LSPosed        未运行"
    fi
  else
    out "  已装模块       未知（无 root 中继）"
  fi
  if [ "$_up" = 1 ]; then
    if asroot 'mkdir -p /data/local/tmp/.glm && mount -t tmpfs none /data/local/tmp/.glm 2>/dev/null && echo YES && umount /data/local/tmp/.glm; rmdir /data/local/tmp/.glm 2>/dev/null' 2>/dev/null | grep -q YES; then
      out "  permissive     有效（mount 通过）"
    else
      out "  permissive     未生效"
    fi
  else
    out "  permissive     未验证（无 root 中继）"
  fi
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
  ck "设备型号 JEF-AN00/HWJEF 或 OXF-AN00/HWOXF" sh -c '[ "$(getprop ro.product.device)" = "HWJEF" ] || [ "$(getprop ro.product.model)" = "JEF-AN00" ] || [ "$(getprop ro.product.device)" = "HWOXF" ] || [ "$(getprop ro.product.model)" = "OXF-AN00" ]'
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
  local _upcmd z
  ensure_root || exit 1

  log "[*] 检查 Magisk payload"
  [ -f "$MAGISK_DIR/setup.sh" ] || die "缺少 $MAGISK_DIR/setup.sh（把 IonStack-EBG/repro/payload 推到该目录）"

  _cur="$(magisk_ver 2>/dev/null)"
  _up_before="$(read_up)"
  if [ -n "${_cur:-}" ]; then
    log "[*] 本 boot 已接管过（$_cur），live 重装"
  fi
  _upcmd="sh $(shquote "$MAGISK_DIR/setup.sh") up"
  for z in "$@"; do
    _upcmd="$_upcmd $(shquote "$z")"
  done
  log "[*] 执行 live 安装（会停/起 zygote，屏幕会闪一下，约 30-90 秒）"
  if ! run_root "$_upcmd"; then
    log "    (setup.sh 返回非 0，继续验证结果)"
  fi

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

  if [ "$#" -gt 0 ]; then
    log ""
    log "[!] 已指定模块 zip：它们会先进 /data/adb/modules_update"
    log "    需要功能 4 启动已安装模块后才会真正生效：sh $0 4"
  fi
  log ""
}

# ---------------------------------------------------------------- 功能 3 ----
# 软重启：只重启 Android 框架（zygote + system_server + 所有应用），
# 内核、root 中继、Magisk 的 live 挂载、uptime 都不变。
# 注意：运行中的 magiskd 不会再次执行 post-fs-data，所以要在 Magisk Manager
# 里新装/更新模块后让模块生效，请用功能 4（它会重新初始化 Magisk 生命周期）。
soft_reboot() {
  ensure_root || exit 1
  _up0="$(read_up)"
  log ""
  log "---------- 软重启（只重启框架，内核不重启） ----------"
  log "    重启前 uptime=${_up0}s"

  _m="$(magisktmp 2>/dev/null || true)"
  _mods_before="$(asroot 'ls -1 /data/adb/modules_update 2>/dev/null | wc -l' 2>/dev/null | tr -d '\r ')"
  case "${_mods_before:-}" in ''|*[!0-9]*) _mods_before=0 ;; esac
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

  _n="$(asroot 'n=0; for d in /data/adb/modules/*/; do [ -d "$d" ] || continue; case "$(basename "$d")" in .core|lost+found) continue ;; esac; n=$((n+1)); done; echo $n' 2>/dev/null | tr -d '\r ')"
  case "${_n:-}" in ''|*[!0-9]*) _n=0 ;; esac
  log "    已生效模块: $_n 个"
  # 注意：这些检查必须用单引号，$_zz/$_zg 是设备端 shell 展开的变量
  if [ -n "$(zygote_pids)" ]; then
    _zline="$(asroot 'zz=$(pidof zygote64); if [ -n "$zz" ]; then grep -ci zygisk /proc/$zz/maps 2>/dev/null | head -1; else echo 0; fi' 2>/dev/null | tr -d "\r" | tail -1)"
    case "${_zline:-}" in ''|*[!0-9]*) _zline=0 ;; esac
    if [ "$_zline" -gt 0 ]; then
      log "    Zygisk 注入: zygote64 maps 里 $_zline 段 libzygisk/zygisk"
    else
      log "    Zygisk 注入: 0 段（Magisk 内置 zygisk 开关为 0，或未装/未启用 Zygisk 模块）"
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
  log "    提示：刚在 Magisk Manager 装了模块、需要让模块生效请用功能 4：sh $0 4"
  log ""
}

# ---------------------------------------------------------------- 功能 4 ----
# 启动已安装模块：Magisk Manager 安装模块后，模块文件在 modules_update 或
# 带 update 标记，而运行中的 magiskd 已经过了 post-fs-data 阶段，不会再次
# 执行模块脚本。这里复用 setup.sh up 重新初始化 live Magisk（不动
# /data/adb 下的模块目录与 magisk.db），让 magiskd 重新走一遍：
#   post-fs-data（迁移 modules_update、执行模块脚本）
#   → start zygote（注入 Zygisk）
#   → service（启动 lspd 等）
#   → boot-complete
# 随后验证模块、Zygisk 注入与 LSPosed 状态。
start_modules() {
  ensure_root || exit 1
  local _m _up0 _up1 _cmd _before _after _pend _pend2 _v _z _mlog
  _m="$(magisktmp 2>/dev/null || true)"
  [ -n "${_m:-}" ] || die "Magisk 未接管：请先运行功能 2（Magisk 接管 root）"
  [ -f "$MAGISK_DIR/setup.sh" ] || die "缺少 $MAGISK_DIR/setup.sh（请先部署 Magisk payload 或运行功能 2）"
  _up0="$(read_up)"

  log ""
  log "---------- 启动已安装模块（Magisk 生命周期，内核不重启） ----------"
  _before="$(asroot 'for d in /data/adb/modules/*/; do [ -d "$d" ] || continue; id=$(basename "$d"); [ "$id" = ".core" ] && continue; st=启用; [ -e "$d/disable" ] && st=禁用; [ -e "$d/update" ] && st=待更新; printf "%s(%s) " "$id" "$st"; done' 2>/dev/null | tr -d "\r")"
  log "    当前模块: ${_before:-（无）}"
  _pend="$(asroot 'ls /data/adb/modules_update 2>/dev/null | tr "\n" " "' 2>/dev/null | tr -d "\r")"
  [ -n "${_pend:-}" ] && log "    待安装/更新: $_pend"

  log "[*] 重新初始化 Magisk 并触发 post-fs-data → zygote → service → boot-complete..."
  log "    （会停止/拉起 zygote，屏幕会闪一下，约 20-40 秒）"
  _cmd="sh $(shquote "$MAGISK_DIR/setup.sh") up"
  if ! run_root "$_cmd"; then
    warn "setup.sh up 返回非 0，继续验证结果"
  fi
  sleep 2

  log ""
  log "[*] 验证"
  _up1="$(read_up)"
  if [ -n "${_up1:-}" ] && [ -n "${_up0:-}" ] && [ "$_up1" -ge "$_up0" ]; then
    log "    uptime    : ${_up0}s -> ${_up1}s（内核没重启）"
  else
    warn "uptime 异常（${_up0}s -> ${_up1}s），可能发生了硬重启"
  fi
  root_up && log "    root 中继 : 仍在" || warn "root 中继消失，需要重新执行功能 1/2"
  _v="$(magisk_ver 2>/dev/null)"
  if [ -n "${_v:-}" ]; then
    log "    Magisk    : $_v / magiskd $(pidof magiskd >/dev/null 2>&1 && echo 运行中 || echo 未运行)"
  else
    warn "Magisk 未就绪"
  fi
  asroot "su -c id" 2>/dev/null | head -1 | grep -q 'uid=0' \
    && log "    su        : uid=0(root)" \
    || warn "su 未返回 uid=0（可重新运行功能 2 授权 shell）"
  _after="$(asroot 'for d in /data/adb/modules/*/; do [ -d "$d" ] || continue; id=$(basename "$d"); [ "$id" = ".core" ] && continue; st=启用; [ -e "$d/disable" ] && st=禁用; printf "%s(%s) " "$id" "$st"; done' 2>/dev/null | tr -d "\r")"
  log "    已装模块  : ${_after:-（无）}"
  _pend2="$(asroot 'ls /data/adb/modules_update 2>/dev/null | tr "\n" " "' 2>/dev/null | tr -d "\r")"
  if [ -n "${_pend2:-}" ]; then
    warn "仍有待生效模块: $_pend2"
  else
    log "    modules_update: 空（待生效模块已迁移并执行）"
  fi
  _z="$(asroot 'for z in $(pidof zygote64 zygote 2>/dev/null); do printf "%s:%s " "$z" "$(grep -ci zygisk /proc/$z/maps 2>/dev/null)"; done' 2>/dev/null | tr -d "\r")"
  log "    Zygisk 注入: ${_z:-（zygote 未运行）}"
  if asroot 'pidof lspd >/dev/null 2>&1'; then
    log "    LSPosed   : 运行中 (lspd)"
  else
    log "    LSPosed   : 未运行（未装或模块未启用）"
  fi
  _mlog="$(asroot 'grep -E "exec \[(post-fs-data|service)" /cache/magisk.log 2>/dev/null | tail -8' 2>/dev/null | tr -d "\r")"
  if [ -n "${_mlog:-}" ]; then
    log "    最近运行的模块脚本:"
    printf '%s\n' "$_mlog" | while IFS= read -r l; do log "      $l"; done
  fi
  log ""
}

# ---------------------------------------------------------------- 菜单 ------
usage() {
  cat <<EOF
ghostlock.sh — AN00 (JEF-AN00 / OXF-AN00) 多模式入口

  sh $0            交互菜单
  sh $0 0          状态
  sh $0 1          功能 1：root shell
  sh $0 2 [zip]    功能 2：Magisk 接管 root（可带模块 zip）
  sh $0 3          功能 3：软重启（只重启框架）
  sh $0 4          功能 4：启动已安装模块（Magisk Manager 装的模块）
  sh $0 check      环境自检

环境变量:
  GHOSTLOCK_BIN   默认 /data/local/tmp/ghostlock
  MAGISK_DIR      默认 /data/local/tmp/magisk-adb
  SKIP_WAIT=1     不打印开机未稳定的警告（仍然直接提权）
  QUIET=1         只写日志
EOF
}

menu() {
  while :; do
    printf '\n======== ghostlock.sh / AN00 (JEF/OXF) ========\n'
    printf '  1) root shell\n'
    printf '  2) Magisk 接管 root\n'
    printf '  3) 软重启（只重启框架，内核不重启）\n'
    printf '  4) 启动已安装模块（Magisk Manager 装的模块）\n'
    printf '  0) 状态\n'
    printf '  c) 环境自检\n'
    printf '  q) 退出\n'
    printf '选择: '
    if ! read -r c; then exit 0; fi
    case "$c" in
      1) mode_shell ;;
      2) mode_magisk ;;
      3) soft_reboot ;;
      4) start_modules ;;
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
  4|modules|start-modules) start_modules ;;
  check|selfcheck) selfcheck ;;
  -h|--help|help) usage ;;
  *) usage; exit 2 ;;
esac
exit 0
