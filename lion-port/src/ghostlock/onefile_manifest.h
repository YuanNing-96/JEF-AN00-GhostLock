/* 由 tools/pack_onefile.py 生成，请勿手改。 */
#ifndef ONEFILE_MANIFEST_H
#define ONEFILE_MANIFEST_H

struct of_item {
    const char *rel;      /* 相对 /data/local/tmp 的路径 */
    const unsigned char *start, *end;
    unsigned mode;        /* 释放后的权限位 */
};

extern const unsigned char of_0_start[], of_0_end[];
extern const unsigned char of_1_start[], of_1_end[];
extern const unsigned char of_2_start[], of_2_end[];
extern const unsigned char of_3_start[], of_3_end[];
extern const unsigned char of_4_start[], of_4_end[];
extern const unsigned char of_5_start[], of_5_end[];
extern const unsigned char of_6_start[], of_6_end[];
extern const unsigned char of_7_start[], of_7_end[];
extern const unsigned char of_8_start[], of_8_end[];
extern const unsigned char of_9_start[], of_9_end[];
extern const unsigned char of_10_start[], of_10_end[];
extern const unsigned char of_11_start[], of_11_end[];
extern const unsigned char of_12_start[], of_12_end[];
extern const unsigned char of_13_start[], of_13_end[];
extern const unsigned char of_14_start[], of_14_end[];
extern const unsigned char of_15_start[], of_15_end[];

static const struct of_item OF_ITEMS[] = {
    {".ghostlock-bundle/ghostlock", of_0_start, of_0_end, 0755},
    {".ghostlock-bundle/ghostlock.sh", of_1_start, of_1_end, 0755},
    {"magisk-adb/busybox", of_2_start, of_2_end, 0755},
    {"magisk-adb/grant.sh", of_3_start, of_3_end, 0755},
    {"magisk-adb/magisk", of_4_start, of_4_end, 0755},
    {"magisk-adb/magisk32", of_5_start, of_5_end, 0755},
    {"magisk-adb/magiskboot", of_6_start, of_6_end, 0755},
    {"magisk-adb/magiskinit", of_7_start, of_7_end, 0755},
    {"magisk-adb/magiskpolicy", of_8_start, of_8_end, 0755},
    {"magisk-adb/setup.sh", of_9_start, of_9_end, 0755},
    {"magisk-adb/assets/addon.d.sh", of_10_start, of_10_end, 0755},
    {"magisk-adb/assets/app_functions.sh", of_11_start, of_11_end, 0755},
    {"magisk-adb/assets/boot_patch.sh", of_12_start, of_12_end, 0755},
    {"magisk-adb/assets/module_installer.sh", of_13_start, of_13_end, 0755},
    {"magisk-adb/assets/uninstaller.sh", of_14_start, of_14_end, 0755},
    {"magisk-adb/assets/util_functions.sh", of_15_start, of_15_end, 0755},
};
#define OF_COUNT 16

#endif
