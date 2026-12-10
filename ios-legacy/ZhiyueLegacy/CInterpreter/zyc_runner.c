/* 智阅题库 · C 解释器运行桥实现
 * 原理：
 *  - freopen 把真实 stdin/stdout/stderr 指到 TMPDIR 下临时文件；
 *    picoc 的 BasicIOInit 会把 pc->CStdOut 设为（已被重定向的）stdout，
 *    解释程序的 printf 与 picoc 自身的报错（ProgramFail → pc->CStdOut）全部落入该文件。
 *  - 解释器在独立 pthread 上跑，主调线程每 20ms 轮询 done 标志；超时则 detach
 *    放弃该线程并返回超时（Job 结构故意泄漏，避免 use-after-free）。
 *  - 超时不会永久锁死：放弃的作业转入 gAbandoned，跑完后自动回收，后续运行照常进行；
 *    同时最多容忍 ZYC_MAX_ABANDONED 个遗留线程，超过就明确报错让用户重启。
 *  - gLastJob 只在单次运行的等待窗口内有效，用于防重入。 */
#include "zyc_runner.h"
#include "picoc/picoc.h"
#include "picoc/interpreter.h"

#include <stdbool.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/stat.h>

#define ZYC_STACK_SIZE (128000 * 4)
#define ZYC_MAX_OUT    (512 * 1024)
/* 运行期间输出写入上限：死循环 printf 不拦就会一直写临时文件 */
#define ZYC_MAX_OUT_FILE (8 * 1024 * 1024)

typedef struct ZycJobStruct {
    char *src;            /* strdup 的源码副本（超时时随 Job 一起泄漏，worker 仍在读） */
    volatile int done;    /* 0 运行中 / 1 结束 */
    int exitCode;
} ZycJob;

static pthread_mutex_t gRunLock = PTHREAD_MUTEX_INITIALIZER;
static ZycJob *gLastJob = NULL;         /* 当前作业（正常结束后清空） */
static char gInPath[1024], gOutPath[1024], gErrPath[1024];

/* 超时被放弃、但线程可能仍在跑的作业。只保留引用供事后回收，
 * 绝不 free 正在执行的作业（worker 还会写 job->done）。 */
#define ZYC_MAX_ABANDONED 3
static ZycJob *gAbandoned[ZYC_MAX_ABANDONED];
static int gAbandonedCount = 0;

/* 回收已经自己跑完的放弃作业；否则超时一次就永久不能再运行。 */
static void zycReapAbandoned(void) {
    int i = 0;
    while (i < gAbandonedCount) {
        if (gAbandoned[i]->done) {
            free(gAbandoned[i]->src);
            free(gAbandoned[i]);
            gAbandoned[i] = gAbandoned[gAbandonedCount - 1];
            gAbandonedCount--;
        } else {
            i++;
        }
    }
}

static void zycPaths(void) {
    const char *tmp = getenv("TMPDIR");
    size_t n;
    if (tmp == NULL || *tmp == '\0') tmp = "/tmp";
    n = strlen(tmp);
    if (n > 0 && tmp[n - 1] == '/')
        n--;
    snprintf(gInPath,  sizeof(gInPath),  "%.*s/zyc_stdin.txt",  (int)n, tmp);
    snprintf(gOutPath, sizeof(gOutPath), "%.*s/zyc_stdout.txt", (int)n, tmp);
    snprintf(gErrPath, sizeof(gErrPath), "%.*s/zyc_stderr.txt", (int)n, tmp);
}

static char *zycReadFile(const char *path) {
    FILE *f;
    long sz;
    char *buf;
    size_t rd;

    f = fopen(path, "rb");
    if (f == NULL)
        return strdup("");
    fseek(f, 0, SEEK_END);
    sz = ftell(f);
    fseek(f, 0, SEEK_SET);
    if (sz < 0) { fclose(f); return strdup(""); }
    if (sz > ZYC_MAX_OUT) sz = ZYC_MAX_OUT;
    buf = (char *)malloc((size_t)sz + 64);
    if (buf == NULL) { fclose(f); return strdup(""); }
    rd = fread(buf, 1, (size_t)sz, f);
    buf[rd] = '\0';
    fclose(f);
    if (rd >= (size_t)ZYC_MAX_OUT)
        strcat(buf, "\n…（输出过长，已截断）");
    return buf;
}

static void *zycWorker(void *arg) {
    ZycJob *job = (ZycJob *)arg;
    Picoc pc;

    PicocInitialize(&pc, ZYC_STACK_SIZE);
    if (PicocPlatformSetExitPoint(&pc)) {
        /* 解释器报错 / exit()：longjmp 回到这里，错误文本已写入 CStdOut（重定向文件） */
        job->exitCode = pc.PicocExitValue;
    } else {
        PicocParse(&pc, "main.c", job->src, (int)strlen(job->src),
                   true, false, false, false);
        {
            char arg0[] = "program";
            char *argv[2];
            argv[0] = arg0;
            argv[1] = NULL;
            PicocCallMain(&pc, 1, argv);
        }
        job->exitCode = pc.PicocExitValue;
    }
    fflush(stdout);
    fflush(stderr);
    PicocCleanup(&pc);
    job->done = 1;
    return NULL;
}

ZycCResult zyc_run_c(const char *source, const char *stdinText, int timeoutMs) {
    ZycCResult r;
    ZycJob *job = NULL;
    pthread_t th;
    FILE *fin;
    char *outText, *errText, *merged;
    size_t olen, elen;
    int waited = 0;
    int flooded = 0;

    memset(&r, 0, sizeof(r));
    if (source == NULL || *source == '\0') {
        r.exitCode = -2;
        r.output = strdup("（源码为空）");
        return r;
    }
    if (timeoutMs <= 0) timeoutMs = 8000;

    pthread_mutex_lock(&gRunLock);
    zycReapAbandoned();
    if (gLastJob != NULL && !gLastJob->done) {
        pthread_mutex_unlock(&gRunLock);
        r.exitCode = -3;
        r.output = strdup("上一次运行仍未结束，请稍后再试。");
        return r;
    }
    if (gAbandonedCount >= ZYC_MAX_ABANDONED) {
        pthread_mutex_unlock(&gRunLock);
        r.exitCode = -4;
        r.output = strdup("已有多次运行超时仍占用解释器，请完全退出并重启 App 后再试。");
        return r;
    }

    zycPaths();
    fin = fopen(gInPath, "w");
    if (fin != NULL) {
        if (stdinText != NULL && *stdinText != '\0')
            fputs(stdinText, fin);
        fclose(fin);
    } else {
        fin = fopen(gInPath, "w");
        if (fin) fclose(fin);
    }
    /* 重定向三标准流；picoc 初始化时会抓取重定向后的 stdout 作为 CStdOut */
    freopen(gInPath, "r", stdin);
    freopen(gOutPath, "w+", stdout);
    freopen(gErrPath, "w+", stderr);

    job = (ZycJob *)calloc(1, sizeof(ZycJob));
    if (job == NULL) {
        pthread_mutex_unlock(&gRunLock);
        r.exitCode = -2;
        r.output = strdup("内存不足");
        return r;
    }
    job->src = strdup(source);
    gLastJob = job;

    if (pthread_create(&th, NULL, zycWorker, job) != 0) {
        free(job->src);
        free(job);
        gLastJob = NULL;
        pthread_mutex_unlock(&gRunLock);
        r.exitCode = -2;
        r.output = strdup("无法创建解释线程");
        return r;
    }

    while (!job->done && waited < timeoutMs) {
        struct stat st;
        usleep(20 * 1000);
        waited += 20;
        /* 每 100ms 看一眼输出文件，涨到 8 MB 就判定输出洪水，立刻收手。 */
        if (waited % 100 == 0 && stat(gOutPath, &st) == 0 && st.st_size > ZYC_MAX_OUT_FILE) {
            flooded = 1;
            break;
        }
    }

    if (flooded) {
        /* 与超时同样的放弃策略：detach + 遗留回收 + 屏蔽后续输出。 */
        pthread_detach(th);
        if (gAbandonedCount < ZYC_MAX_ABANDONED) gAbandoned[gAbandonedCount++] = job;
        gLastJob = NULL;
        freopen("/dev/null", "w", stdout);
        freopen("/dev/null", "w", stderr);
        r.timedOut = 1;
        r.exitCode = -1;
        r.output = strdup("⏱ 运行已停止：程序输出超过 8 MB，疑似死循环或过量打印。\n"
                          "程序可能仍在后台运行；减少输出后可以直接再次点「测试运行」。");
        pthread_mutex_unlock(&gRunLock);
        return r;
    }

    if (!job->done) {
        /* 超时：不做 pthread_cancel（可能打断 stdio 锁导致后续死锁），只 detach 并放弃。
           job/src 故意泄漏——worker 稍后仍会写它们，由 zycReapAbandoned 在其跑完后回收。
           把 stdout/stderr 指向 /dev/null，避免遗留线程的输出混进下一次运行。 */
        pthread_detach(th);
        if (gAbandonedCount < ZYC_MAX_ABANDONED) gAbandoned[gAbandonedCount++] = job;
        gLastJob = NULL;
        freopen("/dev/null", "w", stdout);
        freopen("/dev/null", "w", stderr);
        r.timedOut = 1;
        r.exitCode = -1;
        r.output = strdup("⏱ 运行超时：程序可能存在死循环或计算量过大，已停止等待。\n"
                          "程序可能仍在后台运行；修改代码后可以直接再次点「测试运行」。");
        pthread_mutex_unlock(&gRunLock);
        return r;
    }

    pthread_join(th, NULL);
    r.exitCode = job->exitCode;
    free(job->src);
    free(job);
    gLastJob = NULL;

    outText = zycReadFile(gOutPath);
    errText = zycReadFile(gErrPath);
    olen = strlen(outText);
    elen = strlen(errText);
    merged = (char *)malloc(olen + elen + 64);
    if (merged == NULL) {
        r.output = outText;   /* 退化：只给 stdout */
        free(errText);
    } else {
        memcpy(merged, outText, olen);
        if (elen > 0) {
            memcpy(merged + olen, "\n[runtime] ", 11);
            memcpy(merged + olen + 11, errText, elen);
            merged[olen + 11 + elen] = '\0';
        } else {
            merged[olen] = '\0';
        }
        free(outText);
        free(errText);
        r.output = merged;
    }
    pthread_mutex_unlock(&gRunLock);
    return r;
}

void zyc_free_result(ZycCResult *r) {
    if (r != NULL && r->output != NULL) {
        free(r->output);
        r->output = NULL;
    }
}
