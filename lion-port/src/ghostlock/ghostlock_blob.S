/*
 * 把 exploit 载荷与 hu 客户端嵌进 ghostlock 单文件。
 * 依赖构建顺序：先产出 build/embed/ghostlock_cve.so 与 build/embed/ghostlock_hu
 * （由 build_oxf_an00.sh 在链接 .so 之后复制过去）。
 */
.section .rodata
.balign 16

.global gl_cve_start
.type gl_cve_start, %object
gl_cve_start:
.incbin "build/embed/ghostlock_cve.so"

.global gl_cve_end
.type gl_cve_end, %object
gl_cve_end:
.byte 0

.balign 16

.global gl_hu_start
.type gl_hu_start, %object
gl_hu_start:
.incbin "build/embed/ghostlock_hu"

.global gl_hu_end
.type gl_hu_end, %object
gl_hu_end:
.byte 0
