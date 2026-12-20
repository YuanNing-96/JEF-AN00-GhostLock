#!/system/bin/sh
M=/debug_ramdisk/magisk
$M --sqlite "INSERT OR REPLACE INTO settings (key,value) VALUES('zygisk',0)"
echo rc=$?
$M --sqlite "select * from settings"
