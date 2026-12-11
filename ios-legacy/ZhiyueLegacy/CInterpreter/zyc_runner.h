/* 智阅题库 · C 解释器运行桥（picoc 嵌入）
 * 单文件接口：把一段 C 源码交给 picoc 解释执行，捕获 stdout/stderr 与错误行号。
 * 线程模型：内部起 pthread 跑解释器 + 超时看护；同一时刻只允许一个运行。 */
#ifndef ZYC_RUNNER_H
#define ZYC_RUNNER_H

#ifdef __cplusplus
extern "C" {
#endif

typedef struct ZycCResultStruct {
    int exitCode;    /* 解释器退出码；-1=超时 -2=空源码 -3=上一次运行未结束 -4=遗留超时作业过多 */
    int timedOut;    /* 1 = 超时（疑似死循环），工作线程被放弃（detach） */
    char *output;    /* 程序输出 + 错误信息合并文本（malloc，需 zyc_free_result 释放） */
} ZycCResult;

/* 运行一段 C 源码。stdinText 作为程序的标准输入（可为 NULL）。
 * timeoutMs 建议 5000~10000。阻塞调用，请在后台线程执行。 */
ZycCResult zyc_run_c(const char *source, const char *stdinText, int timeoutMs);

void zyc_free_result(ZycCResult *r);

#ifdef __cplusplus
}
#endif

#endif /* ZYC_RUNNER_H */
