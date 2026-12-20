# OXF-AN00 构建说明（自包含源码树）

本目录是 `oxf-an00-port-main`（移植层）与上游 `IonStack-EBG`（公共内核利用源码）
合并后的**自包含构建仓库**：可直接本地编译，也可推送到 GitHub 由 Actions 自动编译。

## 最终产物：两个文件，对应 ghostlock.sh 四功能

| 产物 | 平台 | 说明 |
| --- | --- | --- |
| `repro/bin/oxf-an00-onefile` | Android (AArch64) | 单文件自解压 ELF，含 1/2/3/4 四功能 |
| `repro/bin/oxf-an00-onefile.exe` | Windows | 启动器，内嵌上面的 onefile，用系统 adb push + 执行四功能（等价 `ghostlock.bat`） |

四功能 = `ghostlock.sh` 的 **1 root shell / 2 Magisk 接管 / 3 软重启 / 4 启动模块**。

### Android 单文件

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

## Windows 启动器（oxf-an00-onefile.exe）

`repro/bin/oxf-an00-onefile.exe` 是 Windows 原生程序（C++/MinGW），**内嵌了上面的
Android onefile**。运行时：释放到临时目录 → 用系统 PATH 的 `adb` push 到手机
`/data/local/tmp/oxf-an00-onefile` → chmod → 按参数执行对应功能。行为等价于
`repro/ghostlock.bat`，但不依赖批处理解释器、中文输出更稳。

```bat
oxf-an00-onefile.exe          :: 交互菜单
oxf-an00-onefile.exe 1        :: root shell
oxf-an00-onefile.exe 2        :: Magisk 接管
oxf-an00-onefile.exe 2 C:\mod.zip  :: Magisk 接管并推送本地模块 zip
oxf-an00-onefile.exe 3        :: 软重启
oxf-an00-onefile.exe 4        :: 启动已安装模块
oxf-an00-onefile.exe 0        :: 状态
oxf-an00-onefile.exe check    :: 环境自检
```

- 需要 `adb` 在系统 PATH（本机已装）。若不在，用环境变量指定：`set ADB=C:\path\to\adb.exe`
- 只需这一个 exe，不用另外 push 任何文件到手机——onefile 已内嵌其中
- **交互菜单循环**：无参数运行时进入菜单，执行完一个功能会回到主菜单；只有选 `q` 才退出。带参数运行（如 `exe 2`）则执行一次就退出，方便批处理调用
- 核心 exploit 代码依赖 Linux/Android 内核机制，无法在 Windows 原生运行；exe 只是 adb 驱动器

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

再构建 Windows 启动器（需 g++/objcopy 在 PATH）：

```bash
cd windows-launcher
bash build_launcher.sh          # 产出 oxf-an00-onefile.exe 并复制到 repro/bin/
```

## 构建流程

Android onefile（6 步）：
1. exp64（静态写原语）→ `fix_tls.py` 修 PT_TLS 对齐
2. hu（PIE 客户端）
3. cve-2026-43499（LD_PRELOAD .so，内嵌 exp64）
4. ghostlock-core（静态提权核心，内嵌 .so + hu）
5. 打包 16 个资源 → `.incbin` 汇编 + manifest
6. onefile（静态自解压总入口）→ 最终 `repro/bin/oxf-an00-onefile`

Windows exe：objcopy 把 onefile 转成 `.o`（`_binary_payload_bin_*` 符号）→
g++ 链接 `launcher.cpp` → `repro/bin/oxf-an00-onefile.exe`。

构建脚本内置三层校验：
- `check_onefile.py`：onefile 内嵌的 16 个资源与源文件逐字节一致
- `verify_offsets.py`：92/92 项偏移 + 预处理 must/must_not + 二进制结构
- 生成 `SHA256SUMS`（Android）与 `SHA256SUMS.exe`（Windows，CI 中）

## GitHub Actions

**仅手动触发**：`.github/workflows/build.yml` 只保留 `workflow_dispatch`，普通
`git push` 不会再触发构建。手动 Run workflow 时：下载并校验官方 NDK r30
（SHA-1 固定，带缓存）→ 编译 Android onefile → 内置自检 → 装 mingw-w64 交叉编译
Windows exe → 校验 exe 内嵌 onefile → 上传两个 artifact：
`android-oxf-an00-onefile-<sha>` 和 `windows-oxf-an00-onefile-exe-<sha>`（保留 90 天）。

### 手动运行 + 发布到 Release

在 GitHub 仓库 **Actions → build-binaries → Run workflow** 手动触发，有两个选项：

| 选项 | 默认 | 说明 |
| --- | --- | --- |
| `添加到 GitHub Release` | **关** | 开启后把两个产物 + 校验清单发布到 GitHub Release |
| `Release tag` | 空 | 留空则自动生成 `dev-<short-sha>`；已存在的 tag 会追加/覆盖资源 |

默认关闭时只上传 artifact、不动 Release。只有勾选"添加到 GitHub Release"
才会创建/更新 Release。由于 workflow 仅支持手动触发，所有构建都由 Run workflow
发起。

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
