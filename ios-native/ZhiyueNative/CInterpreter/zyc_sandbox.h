/* 智阅题库 · C 解释器沙箱与本机内存预算接口
 * F-035：解释执行的 C 代码不能直接访问宿主文件系统与环境变量。
 * F-036：程序可见的 malloc/calloc/realloc 走带累计上限的堆分配器，超限返回 NULL。 */
#ifndef ZYC_SANDBOX_H
#define ZYC_SANDBOX_H

#include <stdio.h>
#include <stddef.h>

/* 宿主文件/环境 API：一律拒绝（errno = EACCES / 返回 NULL） */
FILE *zyc_sandbox_fopen(const char *path, const char *mode);
FILE *zyc_sandbox_freopen(const char *path, const char *mode, FILE *stream);
int zyc_sandbox_remove(const char *path);
int zyc_sandbox_rename(const char *oldpath, const char *newpath);
FILE *zyc_sandbox_tmpfile(void);
char *zyc_sandbox_getenv(const char *name);

/* 单次运行的堆预算（每线程独立，worker 开始前调用 zyc_heap_begin 重置） */
void zyc_heap_begin(void);
int zyc_heap_exceeded(void);
void *zyc_heap_malloc(size_t n);
void *zyc_heap_calloc(size_t nmemb, size_t size);
void *zyc_heap_realloc(void *ptr, size_t n);
void zyc_heap_free(void *ptr);

#endif /* ZYC_SANDBOX_H */
