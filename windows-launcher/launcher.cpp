// oxf-an00-onefile.exe — Windows 启动器
//
// 作用：把内嵌的 Android 单文件 oxf-an00-onefile 释放到临时目录，用系统 PATH
// 里的 adb 推送到手机 /data/local/tmp/，再按参数执行对应功能。
// 功能与 repro/ghostlock.bat 等价，但不依赖批处理解释器，中文输出更稳。
//
// 用法:
//   oxf-an00-onefile.exe           交互菜单
//   oxf-an00-onefile.exe 0/1/2/3/4/check
//   oxf-an00-onefile.exe 2 <本地模块.zip>    Magisk 接管并推送模块
//   oxf-an00-onefile.exe --status / --help / --version
//
// 环境变量:
//   ADB         adb 可执行文件路径，默认从 PATH 搜索 adb.exe

#ifndef UNICODE
#define UNICODE
#endif
#ifndef _UNICODE
#define _UNICODE
#endif
#include <windows.h>

#include <cstdarg>
#include <cstdio>
#include <cstdlib>
#include <string>
#include <vector>

static const wchar_t *REMOTE = L"/data/local/tmp/oxf-an00-onefile";

static void set_console_utf8() {
  SetConsoleOutputCP(CP_UTF8);
  SetConsoleCP(CP_UTF8);
}

static void say(const char *fmt, ...) {
  va_list ap;
  va_start(ap, fmt);
  vprintf(fmt, ap);
  va_end(ap);
  printf("\n");
  fflush(stdout);
}

static std::wstring temp_path() {
  wchar_t buf[MAX_PATH];
  DWORD n = GetTempPathW(MAX_PATH, buf);
  if (n == 0 || n > MAX_PATH) {
    return L"oxf-an00-onefile.tmp";
  }
  wchar_t file[MAX_PATH];
  swprintf(file, MAX_PATH, L"%sioxf-an00-onefile-%lu", buf,
           (unsigned long)GetCurrentProcessId());
  return std::wstring(file);
}

// objcopy 把 onefile 转成 .o 后导出的符号（见 build_launcher.sh）。
extern "C" {
extern const unsigned char _binary_payload_bin_start[];
extern const unsigned char _binary_payload_bin_end[];
}

// 从内嵌的 .rodata 释放 onefile 到临时文件，返回路径。
static bool extract_resource(std::wstring &out) {
  const unsigned char *data = _binary_payload_bin_start;
  DWORD size = (DWORD)(_binary_payload_bin_end - _binary_payload_bin_start);
  if (!data || size == 0) {
    say("[X] 内嵌 onefile 为空（exe 可能未正确构建）");
    return false;
  }
  out = temp_path();
  HANDLE f = CreateFileW(out.c_str(), GENERIC_WRITE, 0, NULL, CREATE_ALWAYS,
                         FILE_ATTRIBUTE_NORMAL, NULL);
  if (f == INVALID_HANDLE_VALUE) {
    say("[X] 无法创建临时文件（%lu）", (unsigned long)GetLastError());
    return false;
  }
  DWORD written = 0;
  BOOL ok = WriteFile(f, data, size, &written, NULL);
  CloseHandle(f);
  if (!ok || written != size) {
    say("[X] 写临时文件失败");
    return false;
  }
  say("[*] 已释放内嵌 onefile 到临时目录（%lu 字节）", (unsigned long)size);
  return true;
}

// 从 ADB 环境变量或 PATH 定位 adb.exe 的绝对路径。
static std::wstring find_adb() {
  const char *env = getenv("ADB");
  if (env && *env) {
    int n = MultiByteToWideChar(CP_UTF8, 0, env, -1, NULL, 0);
    std::vector<wchar_t> w(n);
    MultiByteToWideChar(CP_UTF8, 0, env, -1, w.data(), n);
    return std::wstring(w.data());
  }
  wchar_t buf[MAX_PATH];
  DWORD n = SearchPathW(NULL, L"adb.exe", NULL, MAX_PATH, buf, NULL);
  if (n > 0 && n < MAX_PATH) {
    return std::wstring(buf);
  }
  return L"adb.exe";  // 让 CreateProcess 自己报友好错误
}

// 给参数加引号（含空格/中文时必需）。
static std::wstring quote(const std::wstring &s) { return L"\"" + s + L"\""; }

// 同步执行 adb，继承控制台输出，返回退出码。
// 用显式 lpApplicationName（adb 绝对路径）+ 逐参数加引号的命令行，
// 因此 adb 路径含空格（如 "C:\Program Files\...\adb.exe"）也能正确执行。
static int run_adb(const std::wstring &adb, const std::vector<std::wstring> &args) {
  std::wstring cmdline = quote(adb);
  for (const std::wstring &a : args) {
    cmdline += L" " + quote(a);
  }
  STARTUPINFOW si;
  PROCESS_INFORMATION pi;
  ZeroMemory(&si, sizeof(si));
  ZeroMemory(&pi, sizeof(pi));
  si.cb = sizeof(si);
  std::vector<wchar_t> buf(cmdline.begin(), cmdline.end());
  buf.push_back(L'\0');
  BOOL ok = CreateProcessW(adb.c_str(), buf.data(), NULL, NULL, TRUE, 0,
                           NULL, NULL, &si, &pi);
  if (!ok) {
    say("[X] 启动 adb 失败（%lu）。请确认 adb 在 PATH 中，或用 ADB 环境变量指定路径。",
        (unsigned long)GetLastError());
    return -1;
  }
  WaitForSingleObject(pi.hProcess, INFINITE);
  DWORD code = 0;
  GetExitCodeProcess(pi.hProcess, &code);
  CloseHandle(pi.hProcess);
  CloseHandle(pi.hThread);
  return (int)code;
}

static void usage() {
  printf(
      "oxf-an00-onefile.exe — Windows 启动器（OXF-AN00 四功能）\n"
      "\n"
      "用法:\n"
      "  oxf-an00-onefile.exe            交互菜单\n"
      "  oxf-an00-onefile.exe 0          状态（root / Magisk / 模块 / Zygisk）\n"
      "  oxf-an00-onefile.exe 1          root shell\n"
      "  oxf-an00-onefile.exe 2 [zip]    Magisk 接管 root（可带本地模块 zip）\n"
      "  oxf-an00-onefile.exe 3          软重启（只重启框架）\n"
      "  oxf-an00-onefile.exe 4          启动已安装模块（Zygisk/LSPosed 生效）\n"
      "  oxf-an00-onefile.exe check      环境自检\n"
      "  oxf-an00-onefile.exe --status   只检查 root 中继\n"
      "  oxf-an00-onefile.exe --help | --version\n"
      "\n"
      "环境变量:\n"
      "  ADB    adb 路径，默认从系统 PATH 搜索 adb.exe\n"
      "\n"
      "说明:\n"
      "  运行时释放内嵌的 Android onefile 到临时目录，用 adb push 到手机后执行。\n"
      "  需开启 USB 调试并授权；exploit 每个 boot 只能成功一次，失败请 adb reboot。\n");
}

// adb push + chmod，返回是否就绪
static bool prepare(const std::wstring &adb, const std::wstring &local) {
  say("[*] 检查 adb 与设备连接...");
  if (run_adb(adb, {L"get-state"}) != 0) {
    say("[X] adb 看不到设备，请检查数据线、USB 调试授权，以及 adb 是否在 PATH 中");
    return false;
  }
  say("[*] 推送 onefile 到手机...");
  if (run_adb(adb, {L"push", local, REMOTE}) != 0) {
    say("[X] 推送失败");
    return false;
  }
  run_adb(adb, {L"shell", L"chmod 755 " + std::wstring(REMOTE)});
  return true;
}

// 执行手机上的 onefile，参数原样透传
static int exec_remote(const std::wstring &adb, const std::wstring &mode,
                       const std::wstring &zip_arg = L"") {
  std::wstring shell_arg = std::wstring(REMOTE);
  if (!mode.empty()) {
    shell_arg += L" " + mode;
  }
  if (!zip_arg.empty()) {
    std::wstring devzip = L"/data/local/tmp/repro_module.zip";
    if (run_adb(adb, {L"push", zip_arg, devzip}) != 0) {
      say("[X] 模块 zip 推送失败");
      return 1;
    }
    shell_arg += L" " + devzip;
  }
  // adb shell "<整条命令>"：把远端命令作为一个参数传，避免被拆散
  return run_adb(adb, {L"shell", shell_arg});
}

// 归一化别名；返回是否合法的模式参数
static bool normalize_mode(std::wstring &arg) {
  if (arg == L"status") arg = L"0";
  else if (arg == L"shell" || arg == L"root") arg = L"1";
  else if (arg == L"magisk") arg = L"2";
  else if (arg == L"reboot" || arg == L"soft") arg = L"3";
  else if (arg == L"modules" || arg == L"start-modules") arg = L"4";
  else if (arg == L"selfcheck") arg = L"check";
  else if (arg == L"c" || arg == L"C") arg = L"check";
  const wchar_t *valid[] = {L"0", L"1", L"2", L"3", L"4", L"check", L"--status"};
  for (const wchar_t *v : valid) {
    if (arg == v) return true;
  }
  return false;
}

// 执行一次功能：确保 payload 就绪 → 执行远端。每次重新 push 保证手机上是最新版。
static int run_once(const std::wstring &adb, const std::wstring &local,
                    const std::wstring &mode, const std::wstring &zip_arg) {
  if (!prepare(adb, local)) return 1;
  return exec_remote(adb, mode == L"--status" ? L"--status" : mode,
                     mode == L"2" ? zip_arg : L"");
}

static void print_menu() {
  printf(
      "\n======== oxf-an00-onefile.exe / OXF-AN00 ========\n"
      "  1) root shell\n"
      "  2) Magisk 接管 root\n"
      "  3) 软重启（只重启框架，内核不重启）\n"
      "  4) 启动已安装模块（Magisk Manager 装的模块）\n"
      "  0) 状态\n"
      "  c) 环境自检\n"
      "  q) 退出\n"
      "--------------------------------------------------\n");
}

// 从 stdin 读一行，转成宽字符串
static bool read_line(std::wstring &out) {
  char line[256] = {0};
  if (!fgets(line, sizeof(line), stdin)) return false;
  out.clear();
  for (const char *p = line; *p; ++p) {
    if (*p == '\n' || *p == '\r') break;
    out.push_back((wchar_t)(unsigned char)*p);
  }
  return true;
}

int wmain(int argc, wchar_t **argv) {
  set_console_utf8();

  std::wstring first = argc >= 2 ? argv[1] : L"";
  if (first == L"--help" || first == L"-h" || first == L"help") {
    usage();
    return 0;
  }
  if (first == L"--version") {
    printf("oxf-an00-onefile.exe 1.0 (OXF-AN00 four-function launcher)\n");
    return 0;
  }

  // 释放内嵌 onefile（一次即可，临时文件路径按 pid 固定）
  std::wstring local;
  if (!extract_resource(local)) return 1;
  std::wstring adb = find_adb();

  // 命令行带参数：执行一次后退出（保持脚本/批处理调用兼容）
  if (!first.empty()) {
    std::wstring arg = first;
    if (!normalize_mode(arg)) {
      say("[X] 无效参数。用 --help 查看用法。");
      DeleteFileW(local.c_str());
      return 2;
    }
    std::wstring zip_arg = argc >= 3 ? argv[2] : L"";
    int rc = run_once(adb, local, arg, zip_arg);
    DeleteFileW(local.c_str());
    return rc;
  }

  // 无参数：交互菜单循环，执行完回到菜单，仅 q 退出
  for (;;) {
    print_menu();
    printf("选择: ");
    fflush(stdout);
    std::wstring arg;
    if (!read_line(arg)) break;
    if (arg.empty()) continue;
    if (arg == L"q" || arg == L"Q" || arg == L"exit") break;

    if (!normalize_mode(arg)) {
      say("[X] 无效选择，请重新输入。");
      continue;
    }

    std::wstring zip_arg;
    if (arg == L"2") {
      printf("模块 zip 路径（直接回车跳过）: ");
      fflush(stdout);
      if (!read_line(zip_arg)) break;
    }
    run_once(adb, local, arg, zip_arg);

    printf("\n[完成] 按回车键返回主菜单...\n");
    fflush(stdout);
    std::wstring dummy;
    if (!read_line(dummy)) break;
  }

  DeleteFileW(local.c_str());
  return 0;
}
