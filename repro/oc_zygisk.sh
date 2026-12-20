#!/system/bin/sh
# 独立于 adb 会话：stop -> 起 zygiskd -> start（框架重启会掐掉 adbd，必须 detached）
stop
sleep 3
cd /data/adb/modules/zygisksu || exit 1
ZYGISK_ENABLED=1 setsid ./bin/zygiskd daemon > /data/local/tmp/zn.log 2>&1 &
sleep 2
start
