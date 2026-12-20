# OXF-AN00 构建说明（自包含源码树）

本目录是 `oxf-an00-port-main`（移植层）与上游 `IonStack-EBG`（公共内核利用源码）
合并后的**自包含构建仓库**：可直接本地编译，也可推送到 GitHub 由 Actions 自动编译。

## 目录内容

| 路径 | 来源 | 说明 |
| --- | --- | --- |
| `lion-port/src/targets/OXF-AN00/` | 移植层 | 本机型的 target.h（53 项偏移）+ 实现 |
| `lion-port/src/ghostlock/` | 移植层 | 单文件入口（内嵌 .so + hu） |
| `lion-port/src/kernelsnitch/`、`vmemmap.c`、`common.h` | 上游 IonStack-EBG | 公共 futex-hash / 内存原语 |
| `lion-port/src/offset.h` | 钉死 | `#include "targets/OXF-AN00/target.h"` |
| `tools/` | 移植层 | 偏移推导 / 三层自检 / TLS 修复 |
| `.github/workflows/build.yml` | 本仓库 | GitHub Actions 自动构建 |

产物为 AArch64 Android ELF：`cve-2026-43499`(.so)、`cve-exp64`(static)、
`hu`(PIE)、`ghostlock`(static 单文件)。**不是 Windows exe** —— 核心代码依赖
Linux/Android 内核机制，无法在 Windows 原生运行。

## 本地构建（Windows，系统 PATH 有 C++ 工具即可）

NDK r30 已在本机：`C:\Users\34088\world\exptests\android-ndk-r30`。

```bash
cd lion-port
NDK="C:/Users/34088/world/exptests/android-ndk-r30" \
PYTHON="C:/Users/34088/.workbuddy-ai/binaries/python/versions/3.13.12/python" \
bash build_oxf_an00.sh
```

脚本已处理 Windows 下 `.cmd` wrapper 的临时目录权限问题（改用 `clang.exe
--target=...` 并把临时文件钉到 `build/tmp`）。产物同时写入
`lion-port/build/OXF-AN00/bin/` 与 `repro/bin/`。

Linux/macOS：

```bash
cd lion-port
NDK=/path/to/android-ndk-r30 bash build_oxf_an00.sh
```

## 自检（构建脚本已自动跑一遍，可单独复跑）

```bash
python ../tools/check_ghostlock_blobs.py ../repro/bin
python ../tools/verify_offsets.py \
  --target-h src/targets/OXF-AN00/target.h \
  --clang "<NDK>/toolchains/llvm/prebuilt/<host>/bin/aarch64-linux-android26-clang" \
  --build-dir . \
  --binary build/OXF-AN00/bin/cve-2026-43499 \
  --binary build/OXF-AN00/bin/ghostlock
```

期望：`92/92 项一致`、预处理 must/must_not 通过、内嵌载荷 sha256 一致、`OK`。

## GitHub Actions

推送到 GitHub 后，`.github/workflows/build.yml` 在 `push` / `pull_request` /
手动触发时：

1. 下载并校验官方 NDK r30（`android-ndk-r30-linux.zip`，SHA256 固定），带缓存；
2. 编译四件套；
3. 跑内嵌载荷一致性 + 偏移/预处理/二进制三层自检 + ELF 架构检查；
4. 生成 `SHA256SUMS`，上传为 artifact（保留 90 天）。

在 Actions 页面对应 run 的 Artifacts 区下载 `oxf-an00-binaries-<sha>` 即可。

首次推送：

```bash
git init
git add .
git commit -m "chore: self-contained build tree for OXF-AN00"
git remote add origin <your-repo-url>
git push -u origin main
```

## 免责声明

见根目录 [README.md](README.md) §8。仅用于安全研究与自有设备测试。
