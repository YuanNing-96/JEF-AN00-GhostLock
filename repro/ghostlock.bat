@echo off
chcp 65001 >nul 2>&1
setlocal EnableExtensions
title GhostLock - OXF-AN00

if not defined REPRO_ADB set "REPRO_ADB=adb"
set "ADB=%REPRO_ADB%"
cd /d "%~dp0"

set "GL=/data/local/tmp/ghostlock"
set "HU_D=/data/local/tmp/hu"
set "GL_SH=/data/local/tmp/ghostlock.sh"
set "MAGISK_DIR=/data/local/tmp/magisk-adb"
set "TMPF=%TEMP%\ghostlock_bat.tmp"
set "ARG2=%~2"

rem ---------------------------------------------------------------- 参数 ------
if "%~1"=="" goto MAIN_MENU
set "P1=%~1"
if /i "%P1%"=="0" goto ACT_STATUS
if /i "%P1%"=="status" goto ACT_STATUS
if /i "%P1%"=="1" goto ACT_SHELL
if /i "%P1%"=="shell" goto ACT_SHELL
if /i "%P1%"=="root" goto ACT_SHELL
if /i "%P1%"=="2" goto ACT_MAGISK
if /i "%P1%"=="magisk" goto ACT_MAGISK
if /i "%P1%"=="3" goto ACT_REBOOT
if /i "%P1%"=="reboot" goto ACT_REBOOT
if /i "%P1%"=="soft" goto ACT_REBOOT
if /i "%P1%"=="4" goto ACT_MODULES
if /i "%P1%"=="modules" goto ACT_MODULES
if /i "%P1%"=="start-modules" goto ACT_MODULES
if /i "%P1%"=="check" goto ACT_CHECK
if /i "%P1%"=="selfcheck" goto ACT_CHECK
if /i "%P1%"=="-h" goto ACT_HELP
if /i "%P1%"=="--help" goto ACT_HELP
if /i "%P1%"=="help" goto ACT_HELP
echo [X] 无效参数: %P1%
call :USAGE
goto FINISH_FAIL

rem ---------------------------------------------------------------- 菜单 ------
:MAIN_MENU
call :PREPARE
if errorlevel 1 goto FINISH_FAIL
:MENU_LOOP
echo.
echo ======== ghostlock.bat / OXF-AN00 ========
echo   1^) root shell
echo   2^) Magisk 接管 root
echo   3^) 软重启（只重启框架，内核不重启）
echo   4^) 启动已安装模块（Magisk Manager 装的模块）
echo   0^) 状态
echo   c^) 环境自检
echo   q^) 退出
set "SEL="
set /p "SEL=选择: "
if not defined SEL goto MENU_LOOP
if /i "%SEL%"=="1" goto M_SHELL
if /i "%SEL%"=="shell" goto M_SHELL
if /i "%SEL%"=="2" goto M_MAGISK
if /i "%SEL%"=="magisk" goto M_MAGISK
if /i "%SEL%"=="3" goto M_REBOOT
if /i "%SEL%"=="reboot" goto M_REBOOT
if /i "%SEL%"=="4" goto M_MODULES
if /i "%SEL%"=="modules" goto M_MODULES
if /i "%SEL%"=="0" goto M_STATUS
if /i "%SEL%"=="status" goto M_STATUS
if /i "%SEL%"=="c" goto M_CHECK
if /i "%SEL%"=="check" goto M_CHECK
if /i "%SEL%"=="q" goto FINISH
if /i "%SEL%"=="exit" goto FINISH
echo 无效选择
goto MENU_LOOP

:M_SHELL
call :DO_SHELL
goto MENU_LOOP
:M_MAGISK
set "ARG2="
set /p "ARG2=本地模块 zip 路径，可留空回车: "
call :DO_MAGISK
set "ARG2="
goto MENU_LOOP
:M_REBOOT
call :DO_REBOOT
goto MENU_LOOP
:M_MODULES
call :DO_MODULES
goto MENU_LOOP
:M_STATUS
call :DO_STATUS
goto MENU_LOOP
:M_CHECK
call :DO_CHECK
goto MENU_LOOP

rem ---------------------------------------------------------------- 直接模式 --
:ACT_STATUS
call :PREPARE
if errorlevel 1 goto FINISH_FAIL
call :DO_STATUS
goto FINISH
:ACT_SHELL
call :PREPARE
if errorlevel 1 goto FINISH_FAIL
call :DO_SHELL
goto FINISH
:ACT_MAGISK
call :PREPARE
if errorlevel 1 goto FINISH_FAIL
call :DO_MAGISK
goto FINISH
:ACT_REBOOT
call :PREPARE
if errorlevel 1 goto FINISH_FAIL
call :DO_REBOOT
goto FINISH
:ACT_MODULES
call :PREPARE
if errorlevel 1 goto FINISH_FAIL
call :DO_MODULES
goto FINISH
:ACT_CHECK
call :PREPARE
if errorlevel 1 goto FINISH_FAIL
call :DO_CHECK
goto FINISH
:ACT_HELP
call :USAGE
goto FINISH

rem ---------------------------------------------------------------- 准备 ------
:PREPARE
%ADB% get-state >nul 2>&1
if errorlevel 1 (
  echo [X] adb 看不到设备，请检查数据线和 USB 调试授权
  exit /b 1
)
if not exist "%~dp0bin\ghostlock" (
  echo [X] 缺少 %~dp0bin\ghostlock
  exit /b 1
)
%ADB% push "%~dp0bin\ghostlock" %GL% >nul 2>&1
if errorlevel 1 (
  echo [X] 推送 ghostlock 失败
  exit /b 1
)
if exist "%~dp0bin\hu" %ADB% push "%~dp0bin\hu" %HU_D% >nul 2>&1
if exist "%~dp0ghostlock.sh" %ADB% push "%~dp0ghostlock.sh" %GL_SH% >nul 2>&1
%ADB% shell "chmod 755 %GL% %HU_D% %GL_SH% 2>/dev/null" >nul 2>&1
exit /b 0

:ENSURE_PAYLOAD
%ADB% shell "test -f %MAGISK_DIR%/setup.sh && test -x %MAGISK_DIR%/busybox" >nul 2>&1
if not errorlevel 1 exit /b 0
if not exist "%~dp0magisk-payload\arm64-v8a\magisk" (
  echo [X] 缺少 Magisk payload: %~dp0magisk-payload
  exit /b 1
)
if not exist "%~dp0payload\magisk-43499-device.sh" (
  echo [X] 缺少 %~dp0payload\magisk-43499-device.sh
  exit /b 1
)
echo [*] 推送 Magisk payload 到设备...
%ADB% shell "mkdir -p %MAGISK_DIR%/assets" >nul 2>&1
for %%f in (magisk magisk32 magiskboot magiskinit magiskpolicy busybox) do %ADB% push "%~dp0magisk-payload\arm64-v8a\%%f" "%MAGISK_DIR%/%%f" >nul 2>&1
for %%f in (addon.d.sh app_functions.sh boot_patch.sh module_installer.sh uninstaller.sh util_functions.sh) do %ADB% push "%~dp0magisk-payload\assets\%%f" "%MAGISK_DIR%/assets/%%f" >nul 2>&1
%ADB% push "%~dp0payload\magisk-43499-device.sh" "%MAGISK_DIR%/setup.sh" >nul 2>&1
%ADB% shell "chmod -R 755 %MAGISK_DIR%" >nul 2>&1
exit /b 0

rem ---------------------------------------------------------------- 功能 ------
:DO_STATUS
%ADB% shell "sh %GL_SH% 0"
exit /b %errorlevel%

:DO_CHECK
%ADB% shell "sh %GL_SH% check"
exit /b %errorlevel%

:DO_SHELL
echo [*] 进入 root shell，输入 exit 或 Ctrl-D 退出...
%ADB% shell -t sh %GL_SH% 1
exit /b %errorlevel%

:DO_MAGISK
call :ENSURE_PAYLOAD
if errorlevel 1 exit /b 1
set "DEVZIP="
if not defined ARG2 goto MAGISK_RUN
if "%ARG2%"=="" goto MAGISK_RUN
if not exist "%ARG2%" goto MAGISK_DEVZIP
%ADB% push "%ARG2%" /data/local/tmp/repro_module.zip >nul 2>&1
if errorlevel 1 (
  echo [X] 模块推送失败: %ARG2%
  exit /b 1
)
set "DEVZIP=/data/local/tmp/repro_module.zip"
goto MAGISK_RUN
:MAGISK_DEVZIP
set "DEVZIP=%ARG2%"
:MAGISK_RUN
if defined DEVZIP goto MAGISK_RUNZIP
%ADB% shell sh %GL_SH% 2
exit /b %errorlevel%
:MAGISK_RUNZIP
%ADB% shell sh %GL_SH% 2 "%DEVZIP%"
exit /b %errorlevel%

:DO_REBOOT
%ADB% shell sh %GL_SH% 3
exit /b %errorlevel%

:DO_MODULES
call :ENSURE_PAYLOAD
if errorlevel 1 exit /b 1
%ADB% shell sh %GL_SH% 4
exit /b %errorlevel%

:USAGE
echo ghostlock.bat — OXF-AN00 多模式入口
echo.
echo   ghostlock.bat                交互菜单
echo   ghostlock.bat 0              状态
echo   ghostlock.bat 1              root shell
echo   ghostlock.bat 2 [zip]        Magisk 接管 root，可带本地模块 zip
echo   ghostlock.bat 3              软重启，只重启框架
echo   ghostlock.bat 4              启动已安装模块，Magisk Manager 装的模块
echo   ghostlock.bat check          环境自检
echo.
echo 环境变量:
echo   REPRO_ADB                     adb 路径，默认 adb
exit /b 0

rem ---------------------------------------------------------------- 结束 ------
:FINISH
echo.
rem 双击运行（无参数）时停留窗口；带参数调用不打扰
if "%~1"=="" pause
endlocal
exit /b 0

:FINISH_FAIL
echo.
pause
endlocal
exit /b 1
