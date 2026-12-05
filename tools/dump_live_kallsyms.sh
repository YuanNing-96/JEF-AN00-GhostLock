#!/system/bin/sh
# 在设备上（root）导出 target 关心的符号地址，供 tools/compare_live.py 对账。
# 用法:
#   adb push tools/dump_live_kallsyms.sh /data/local/tmp/
#   adb shell "su -c 'sh /data/local/tmp/dump_live_kallsyms.sh'" > live.txt
echo 0 > /proc/sys/kernel/kptr_restrict
for s in _text selinux_state selinux_avc ashmem_misc ashmem_fops init_task init_cred \
         configfs_read_file configfs_write_bin_file noop_llseek anon_pipe_buf_ops \
         random_table sysctl_bootid security_hook_heads cred_jar mem_section max_pfn \
         memblock nfulnl_logger __per_cpu_offset __cpu_possible_mask panic_on_warn \
         kmalloc_caches _sdata __bss_stop hkip_uid_root_bits hkip_gid_root_bits \
         worker_thread rcu_gp_kthread; do
  awk -v n="$s" '$3==n {print n, $1, $2; exit}' /proc/kallsyms
done
echo 2 > /proc/sys/kernel/kptr_restrict
