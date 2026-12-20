/*
 * onefile — OXF-AN00「开箱即用」单文件入口
 *
 *   adb push oxf-an00-onefile /data/local/tmp/oxf-an00-onefile
 *   adb shell chmod 755 /data/local/tmp/oxf-an00-onefile
 *   adb shell /data/local/tmp/oxf-an00-onefile            # 提权 -> root shell
 *   adb shell /data/local/tmp/oxf-an00-onefile 2           # Magisk 接管
 *   adb shell /data/local/tmp/oxf-an00-onefile 3           # 软重启
 *   adb shell /data/local/tmp/oxf-an00-onefile 4           # 启动已安装模块
 *   adb shell /data/local/tmp/oxf-an00-onefile 0           # 状态
 *   adb shell /data/local/tmp/oxf-an00-onefile check       # 环境自检
 *
 * 原理：本文件把「已在本机验证过的」三样东西嵌进自身，运行时原样释放：
 *   · 提权核心 ghostlock（内嵌 .so + hu 的静态 ELF）
 *   · 多模式脚本 ghostlock.sh
 *   · Magisk payload（busybox / magisk* / setup.sh / assets）
 * 释放后按参数分发：提权类参数直接 exec 提权核心，多模式参数交给
 * ghostlock.sh。它不碰 exploit 本体、不碰提权时序，可靠性等于手工流程。
 *
 * 释放布局（相对 /data/local/tmp/）：
 *   .ghostlock-bundle/ghostlock        提权核心
 *   .ghostlock-bundle/ghostlock.sh     多模式脚本
 *   magisk-adb/...                     Magisk payload（RDIR 硬编码，路径固定）
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <stdarg.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>

#include "onefile_manifest.h"

#define BASE "/data/local/tmp"
#define VERSION "1.0 (OXF-AN00 / all-in-one)"

static void msg(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
static void msg(const char *fmt, ...) {
  va_list ap;
  va_start(ap, fmt);
  vfprintf(stderr, fmt, ap);
  va_end(ap);
  fflush(stderr);
}

/* 目录路径：BASE/<rel 的父目录>。只创建一次，缓存已建路径。 */
static int ensure_parent(const char *rel) {
  const char *slash = strrchr(rel, '/');
  if (!slash) {
    return 0; /* 直接在 BASE 下 */
  }
  size_t dirlen = (size_t)(slash - rel);
  char dir[512];
  if (dirlen + 1 >= sizeof(dir)) {
    msg("onefile: 路径过长: %s\n", rel);
    return -1;
  }
  snprintf(dir, sizeof(dir), "%s/%.*s", BASE, (int)dirlen, rel);
  char *p = dir + strlen(BASE);
  for (; *p; p++) {
    if (*p == '/') {
      *p = '\0';
      if (mkdir(dir, 0700) != 0 && errno != EEXIST) {
        msg("onefile: mkdir %s: %s\n", dir, strerror(errno));
        return -1;
      }
      *p = '/';
    }
  }
  mkdir(dir, 0700); /* 末级目录，EEXIST 忽略 */
  return 0;
}

static int write_item(const struct of_item *it) {
  char path[640];
  snprintf(path, sizeof(path), "%s/%s", BASE, it->rel);

  /* 安全：拒绝符号链接目标，避免被诱导写到别处。 */
  struct stat lst;
  if (lstat(path, &lst) == 0 && S_ISLNK(lst.st_mode)) {
    msg("onefile: 拒绝覆盖符号链接: %s\n", path);
    return -1;
  }

  int fd = open(path, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC | O_NOFOLLOW,
                it->mode);
  if (fd < 0) {
    msg("onefile: open %s: %s\n", path, strerror(errno));
    return -1;
  }
  size_t len = (size_t)(it->end - it->start);
  size_t off = 0;
  while (off < len) {
    ssize_t w = write(fd, it->start + off, len - off);
    if (w < 0) {
      if (errno == EINTR) {
        continue;
      }
      msg("onefile: write %s: %s\n", path, strerror(errno));
      close(fd);
      return -1;
    }
    off += (size_t)w;
  }
  close(fd);
  if (chmod(path, it->mode) != 0) {
    msg("onefile: chmod %s: %s\n", path, strerror(errno));
    return -1;
  }
  return 0;
}

static int extract_all(void) {
  for (int i = 0; i < OF_COUNT; i++) {
    if (ensure_parent(OF_ITEMS[i].rel) != 0) {
      return -1;
    }
    if (write_item(&OF_ITEMS[i]) != 0) {
      return -1;
    }
  }
  return 0;
}

static void usage(FILE *f) {
  fprintf(f,
          "oxf-an00-onefile %s — 单文件开箱即用\n"
          "\n"
          "提权 / 命令:\n"
          "  oxf-an00-onefile                   提权后进入交互式 root shell\n"
          "  oxf-an00-onefile -c 'id'           提权后以 root 执行一条命令\n"
          "  oxf-an00-onefile -f <脚本>         提权后以 root 执行脚本\n"
          "  oxf-an00-onefile --exploit-only    只提权，不起 shell\n"
          "  oxf-an00-onefile --no-exploit      已有中继时直接进 shell\n"
          "  oxf-an00-onefile --status          只检查 root 中继\n"
          "多模式:\n"
          "  oxf-an00-onefile 0                 状态（root / Magisk / 模块 / Zygisk）\n"
          "  oxf-an00-onefile 1                 root shell\n"
          "  oxf-an00-onefile 2 [zip]           Magisk 接管 root（可带本地模块 zip）\n"
          "  oxf-an00-onefile 3                 软重启（只重启框架）\n"
          "  oxf-an00-onefile 4                 启动已安装模块（Zygisk/LSPosed 生效）\n"
          "  oxf-an00-onefile check             环境自检\n"
          "其它:\n"
          "  oxf-an00-onefile --help | --version\n"
          "\n"
          "说明:\n"
          "  · 首次运行会自解压载荷到 " BASE "/（约 6 MB，毫秒级）\n"
          "  · 每台设备每个 boot 只能成功打一次；重复失败需重启\n",
          VERSION);
}

/* 判断参数是否属于「提权核心」；否则按多模式脚本处理。 */
static int is_core_arg(const char *a) {
  if (!a) {
    return 1; /* 无参数：交给核心，由它决定 shell / 提示 */
  }
  if (strcmp(a, "--status") == 0 || strcmp(a, "--exploit-only") == 0 ||
      strcmp(a, "--no-exploit") == 0 || strcmp(a, "--version") == 0 ||
      strcmp(a, "--help") == 0 || strcmp(a, "-h") == 0 ||
      strcmp(a, "-c") == 0 || strcmp(a, "-f") == 0 || a[0] == '-') {
    return 1;
  }
  return 0;
}

/* 多模式：把数字/别名归一成 ghostlock.sh 的参数。 */
static const char *normalize_mode(const char *a) {
  if (!a) {
    return NULL;
  }
  if (strcmp(a, "status") == 0) return "0";
  if (strcmp(a, "shell") == 0 || strcmp(a, "root") == 0) return "1";
  if (strcmp(a, "magisk") == 0) return "2";
  if (strcmp(a, "reboot") == 0 || strcmp(a, "soft") == 0) return "3";
  if (strcmp(a, "modules") == 0 || strcmp(a, "start-modules") == 0) return "4";
  if (strcmp(a, "selfcheck") == 0) return "check";
  if (strcmp(a, "help") == 0 || strcmp(a, "-h") == 0) return "--help";
  return a;
}

int main(int argc, char **argv) {
  if (argc >= 2 && (strcmp(argv[1], "--help") == 0 ||
                    strcmp(argv[1], "help") == 0)) {
    usage(stdout);
    return 0;
  }
  if (argc >= 2 && strcmp(argv[1], "--version") == 0) {
    printf("oxf-an00-onefile %s\n", VERSION);
    return 0;
  }

  /* 不在此处硬性限制 uid：提权核心自己会判断（中继已在时 root 下也能进 shell，
   * 见 README §6.1「root shell 内运行 ghostlock 正常」）。onefile 只负责
   * 自解压与分发，uid 语义完全交给已验证的核心 / 脚本。 */

  if (extract_all() != 0) {
    msg("onefile: 自解压失败\n");
    return 1;
  }

  /* 让 ghostlock.sh 找到解压后的提权核心与 Magisk payload。 */
  setenv("GHOSTLOCK_BIN", BASE "/.ghostlock-bundle/ghostlock", 1);
  setenv("MAGISK_DIR", BASE "/magisk-adb", 1);

  if (is_core_arg(argc >= 2 ? argv[1] : NULL)) {
    /* 提权核心：无参数/命令透传。argv 原样转发（跳过 argv[0]）。 */
    char **a = calloc((size_t)argc + 1, sizeof(char *));
    if (!a) {
      return 1;
    }
    a[0] = (char *)BASE "/.ghostlock-bundle/ghostlock";
    for (int i = 1; i < argc; i++) {
      a[i] = argv[i];
    }
    a[argc] = NULL;
    execv(a[0], a);
    msg("onefile: exec %s: %s\n", a[0], strerror(errno));
    return 127;
  }

  /* 多模式：sh ghostlock.sh <归一化的参数...> */
  const char *mode = normalize_mode(argv[1]);
  char **a = calloc((size_t)argc + 3, sizeof(char *));
  if (!a) {
    return 1;
  }
  a[0] = (char *)"/system/bin/sh";
  a[1] = (char *)BASE "/.ghostlock-bundle/ghostlock.sh";
  a[2] = (char *)mode;
  for (int i = 2; i < argc; i++) {
    a[i + 1] = argv[i];
  }
  a[argc + 1] = NULL;
  execv(a[0], a);
  msg("onefile: exec sh: %s\n", strerror(errno));
  return 127;
}
