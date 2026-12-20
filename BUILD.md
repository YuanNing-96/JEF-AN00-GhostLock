# OXF-AN00 构建说明（自包含源码树 · 单文件交付）

本目录是 `oxf-an00-port-main`（移植层）与上游 `IonStack-EBG`（公共内核利用源码）
合并后的**自包含构建仓库**：可直接本地编译，也可推送到 GitHub 由 Actions 自动编译。

## 最终产物：一个文件

`repro/bin/oxf-an00-onefile` —— **单一 AArch64 静态 ELF，开箱即用，自解压**。

```bash
adb push oxf-an00-onefile /data/local/tmp/oxf-an00-onefile
adb shell chmod 755 /data/local/tmp/oxf-an00-onefile
adb shell /data/local/tmp/oxf-an00-onefile            # 提权 → 交互式 root shell
adb shell /data/local/tmp/oxf-an00-onefile -c 'id'    # 提权 → 以 root 执行一条命令
```

无需再 push 其它脚本或 payload 目录。首次运行时它会自解压约 6 MB 资源到
`/data/local/tmp/`，然后按参数分发到对应功能。

### 全部用法

| 命令 | 功能 |
| --- | --- |
| `oxf-an00-onefile` | 提权 → 交互式 root shell（需 `adb shell -t` 分配 tty） |
| `oxf-an00-onefile -c 'id'` | 提权 → 以 root 执行一条命令 |
| `oxf-an00-onefile -f <脚本>` | 提权 → 以 root 执行脚本 |
| `oxf-an00-onefile --status` | 只检查 root 中继是否在 |
| `oxf-an00-onefile --exploit-only` | 只提权，不起 shell |
| `oxf-an00-onefile 0` | 状态：root / Magisk / 模块 / Zygisk / LSPosed / permissive |
| `oxf-an00-onefile 1` | root shell |
| `oxf-an00-onefile 2 [zip]` | Magisk 接管 root（可带本地模块 zip） |
| `oxf-an00-onefile 3` | 软重启（只重启框架，内核/root 中继/uptime 不变） |
| `oxf-an00-onefile 4` | 启动已安装模块（Zygisk/LSPosed 生效） |
| `oxf-an00-onefile check` | 环境自检 |

别名：`status=0`、`shell/root=1`、`magisk=2`、`reboot/soft=3`、
`modules/start-modules=4`、`selfcheck=check`。

### 自解压布局（运行时）

```
/data/local/tmp/
├── .ghostlock-bundle/
│   ├── ghostlock       提权核心（内嵌 .so + hu 的静态 ELF）
│   └── ghostlock.sh    多模式脚本
└── magisk-adb/         setup.sh / grant.sh / busybox / magisk* / assets/*.sh
```

`ghostlock.sh` 依赖的 `GHOSTLOCK_BIN` / `MAGISK_DIR` 由 onefile 在 exec 前
预设为上述路径；Magisk 的 `setup.sh` 内 `RDIR=/data/local/tmp/magisk-adb`
硬编码，与释放布局一致，因此无需修改任何已验证脚本。

**重要**：onefile 不碰 exploit 本体、不碰提权时序，只是把已在本机验证过的
提权核心 + 脚本 + payload 打包成一个自解压 ELF，可靠性等于手工流程。

## 为什么不是 Windows exe

核心代码依赖 Linux/Android 内核机制（futex/PI、KASLR、CFI、aarch64 汇编、
Bionic linker），无法编译成 Windows 原生程序。交付物是 Android 上运行的 ELF。

## 本地构建（Windows，系统 PATH 有 C++ 工具即可）

NDK r30 已在本机：`C:\Users\34088\world\exptests\android-ndk-r30`。

```bash
cd lion-port
NDK="C:/Users/34088/world/exptests/android-ndk-r30" \
PYTHON="C:/Users/34088/.workbuddy-ai/binaries/python/versions/3.13.12/python" \
bash build_oxf_an00.sh
```

脚本已处理 Windows 下 `.cmd` wrapper 的临时目录权限问题（改用 `clang.exe
--target=...` 并把临时文件钉到 `build/tmp`）。产出 `repro/bin/oxf-an00-onefile`。

Linux/macOS：

```bash
cd lion-port
NDK=/path/to/android-ndk-r30 bash build_oxf_an00.sh
```

## 构建流程（6 步）

1. exp64（静态写原语）→ `fix_tls.py` 修 PT_TLS 对齐
2. hu（PIE 客户端）
3. cve-2026-43499（LD_PRELOAD .so，内嵌 exp64）
4. ghostlock-core（静态提权核心，内嵌 .so + hu）
5. 打包 16 个资源 → `.incbin` 汇编 + manifest
6. onefile（静态自解压总入口）→ 最终 `repro/bin/oxf-an00-onefile`

构建脚本内置三层校验：
- `check_onefile.py`：onefile 内嵌的 16 个资源与源文件逐字节一致
- `verify_offsets.py`：92/92 项偏移 + 预处理 must/must_not + 二进制结构
- 生成 `SHA256SUMS`

## GitHub Actions

推送到 GitHub 后，`.github/workflows/build.yml` 在 `push` / `pull_request` /
手动触发时：下载并校验官方 NDK r30（SHA256 固定，带缓存）→ 编译 → 内置自检 →
检查 ELF 架构 → 上传单文件 artifact `oxf-an00-onefile-<sha>`（保留 90 天）。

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
