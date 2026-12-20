#!/system/bin/sh
echo "--- permissive test:"
mkdir -p /data/local/tmp/mt2
if mount -t tmpfs none /data/local/tmp/mt2; then
  echo MOUNT_OK
  umount /data/local/tmp/mt2
else
  echo MOUNT_DENIED
fi
echo "--- dmesg anomalies:"
dmesg | grep -iE 'panic|oops|BUG:|call trace|CFI failure' | tail -15
echo "--- rc=$?"
echo "--- selinux avc denies (last 3):"
dmesg | grep -c 'avc: denied'
echo "--- magisk:"
/debug_ramdisk/magisk -v
echo "--- su id:"
su -c id
