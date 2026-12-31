/* 智阅题库 · C 解释器运行桥实现
 * 原理：
 *  - 每次运行创建独立的 stdin/stdout/stderr 临时文件；worker 在 PicocInitialize
 *    之后把 pc->CStdIn/CStdOut/CStdErr 以及暴露给解释程序的 stdin/stdout/stderr
 *    变量全部指向本任务私有文件。不再重定向进程级标准流，超时遗留的旧线程
 *    只能写自己那份（已 unlink 的）文件，不会污染下一次运行。
 *  - 输出文件用自定义写回调的 FILE（iOS funopen / Linux fopencookie）：
 *    每个任务落盘总量硬上限 8 MB（stdout+stderr 合计），超限部分静默丢弃。
 *    这样即使被放弃的线程还在死循环打印，也撑不爆磁盘；字节计数同时用于
 *    运行期间的输出洪水检测。
 *  - 解释器在独立 pthread 上跑，done 用 C11 原子变量（release/acquire）传递，
 *    主调线程每 20ms 轮询；超时或输出洪水则 detach 放弃该线程并立即返回。
 *  - iOS 上无法安全强杀线程：放弃的作业转入 gAbandoned，临时文件立刻 unlink，
 *    线程自己跑完后由 zycReapAbandoned 回收；同时最多容忍 ZYC_MAX_ABANDONED
 *    个遗留任务，超过就明确报错让用户重启 App。
 *  - gLastJob 只在单次运行的等待窗口内有效，用于防重入。 */
#define _GNU_SOURCE
#include "zyc_runner.h"
#include "zyc_sandbox.h"
#include "picoc/picoc.h"
#include "picoc/interpreter.h"

#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include <unistd.h>

#define ZYC_STACK_SIZE (128000 * 4)
#define ZYC_MAX_OUT    (512 * 1024)
/* 每任务输出落盘硬上限（stdout+stderr 合计）：死循环 printf 也撑不爆磁盘 */
#define ZYC_MAX_OUT_FILE (8 * 1024 * 1024)
/* 单次运行程序可见堆的累计上限（F-036）：防止无限 malloc 触发系统 jetsam */
#define ZYC_MAX_HEAP (32u * 1024u * 1024u)

/* ---------- F-035：解释程序可见的宿主文件 / 环境 API 一律禁用 ---------- */
FILE *zyc_sandbox_fopen(const char *path, const char *mode) { (void)path; (void)mode; errno = EACCES; return NULL; }
FILE *zyc_sandbox_freopen(const char *path, const char *mode, FILE *stream) { (void)path; (void)mode; (void)stream; errno = EACCES; return NULL; }
int zyc_sandbox_remove(const char *path) { (void)path; errno = EACCES; return -1; }
int zyc_sandbox_rename(const char *oldpath, const char *newpath) { (void)oldpath; (void)newpath; errno = EACCES; return -1; }
FILE *zyc_sandbox_tmpfile(void) { errno = EACCES; return NULL; }
char *zyc_sandbox_getenv(const char *name) { (void)name; return NULL; }

/* ---------- F-036：程序可见堆的累计预算分配器 ---------- */
#define ZYC_HEAP_MAGIC 0x5A594348u
typedef struct ZycHeapHeadStruct {
    uint32_t magic;
    uint32_t reserved;
    size_t total;
} ZycHeapHead;

static _Thread_local size_t tlHeapUsed = 0;
static _Thread_local int tlHeapArmed = 0;
static _Thread_local int tlHeapExceeded = 0;

void zyc_heap_begin(void) {
    tlHeapUsed = 0;
    tlHeapArmed = 1;
    tlHeapExceeded = 0;
}

int zyc_heap_exceeded(void) { return tlHeapExceeded; }

static int zyc_heap_charge(size_t n) {
    if (!tlHeapArmed) return 0;
    if (n > ZYC_MAX_HEAP - tlHeapUsed) { tlHeapExceeded = 1; return -1; }
    tlHeapUsed += n;
    return 0;
}

void *zyc_heap_malloc(size_t n) {
    size_t total;
    ZycHeapHead *h;
    if (n == 0) n = 1;
    if (n > SIZE_MAX - sizeof(ZycHeapHead)) { tlHeapExceeded = 1; return NULL; }
    total = n + sizeof(ZycHeapHead);
    if (zyc_heap_charge(total) != 0) return NULL;
    h = (ZycHeapHead *)malloc(total);
    if (h == NULL) {
        if (tlHeapArmed && tlHeapUsed >= total) tlHeapUsed -= total;
        return NULL;
    }
    h->magic = ZYC_HEAP_MAGIC;
    h->reserved = 0;
    h->total = total;
    return (void *)(h + 1);
}

void zyc_heap_free(void *ptr) {
    ZycHeapHead *h;
    if (ptr == NULL) return;
    h = ((ZycHeapHead *)ptr) - 1;
    if (h->magic != ZYC_HEAP_MAGIC) return;   /* 非本分配器指针：忽略，不释放未知内存 */
    if (tlHeapArmed) {
        if (tlHeapUsed >= h->total) tlHeapUsed -= h->total;
        else tlHeapUsed = 0;
    }
    h->magic = 0;
    free(h);
}

void *zyc_heap_calloc(size_t nmemb, size_t size) {
    size_t n;
    void *p;
    if (nmemb != 0 && size > SIZE_MAX / nmemb) { tlHeapExceeded = 1; return NULL; }
    n = nmemb * size;
    p = zyc_heap_malloc(n);
    if (p != NULL) memset(p, 0, n);
    return p;
}

void *zyc_heap_realloc(void *ptr, size_t n) {
    ZycHeapHead *h, *nh;
    size_t oldTotal, total;
    if (ptr == NULL) return zyc_heap_malloc(n);
    if (n == 0) { zyc_heap_free(ptr); return NULL; }
    h = ((ZycHeapHead *)ptr) - 1;
    if (h->magic != ZYC_HEAP_MAGIC) return NULL;
    if (n > SIZE_MAX - sizeof(ZycHeapHead)) { tlHeapExceeded = 1; return NULL; }
    oldTotal = h->total;
    total = n + sizeof(ZycHeapHead);
    if (total > oldTotal && zyc_heap_charge(total - oldTotal) != 0) return NULL;
    nh = (ZycHeapHead *)realloc(h, total);
    if (nh == NULL) {
        if (total > oldTotal && tlHeapArmed) tlHeapUsed -= (total - oldTotal);
        return NULL;
    }
    nh->magic = ZYC_HEAP_MAGIC;
    nh->reserved = 0;
    nh->total = total;
    if (total < oldTotal && tlHeapArmed) {
        if (tlHeapUsed >= oldTotal - total) tlHeapUsed -= (oldTotal - total);
        else tlHeapUsed = 0;
    }
    return (void *)(nh + 1);
}

typedef struct ZycJobStruct {
    char *src;            /* strdup 的源码副本（放弃时随 Job 保留，worker 仍在读） */
    atomic_int done;      /* 0 运行中 / 1 结束；release 发布，acquire 读取 */
    atomic_long outBytes; /* stdout+stderr 累计输出字节（含超限被丢弃的部分） */
    int exitCode;         /* 只在 done=1 之后读取（release/acquire 保证可见性） */
    FILE *fin, *fout, *ferr;   /* 本任务私有的三标准流，worker 结束时关闭 */
    char inPath[1024], outPath[1024], errPath[1024];
} ZycJob;

/* 输出 Sink：包在真实 fd 外面的自定义 FILE，写满 8 MB 后丢弃后续输出。
 * written 只被 worker 线程触碰；outBytes 是跨线程的原子计数。 */
typedef struct ZycSinkStruct {
    ZycJob *job;
    int fd;
    long written;
} ZycSink;

static long zycSinkPut(ZycSink *s, const char *buf, long n) {
    long room, m, off = 0;
    atomic_fetch_add_explicit(&s->job->outBytes, n, memory_order_relaxed);
    room = ZYC_MAX_OUT_FILE - s->written;
    if (room <= 0) return n;             /* 超限：丢弃，但对 libc 报告成功 */
    m = (n > room) ? room : n;
    while (off < m) {
        ssize_t w = write(s->fd, buf + off, (size_t)(m - off));
        if (w < 0) {
            if (errno == EINTR) continue;
            break;
        }
        off += w;
    }
    s->written += off;
    return n;
}

static int zycSinkClose(void *ctx) {
    ZycSink *s = (ZycSink *)ctx;
    close(s->fd);
    free(s);
    return 0;
}

#if defined(__APPLE__)
static int zycSinkWrite(void *ctx, const char *buf, int n) {
    return (int)zycSinkPut((ZycSink *)ctx, buf, n);
}
static fpos_t zycSinkSeek(void *ctx, fpos_t off, int whence) {
    return lseek(((ZycSink *)ctx)->fd, off, whence);
}
static FILE *zycSinkOpen(ZycJob *job, int fd) {
    ZycSink *s = (ZycSink *)calloc(1, sizeof(ZycSink));
    FILE *f;
    if (s == NULL) return NULL;
    s->job = job;
    s->fd = fd;
    f = funopen(s, NULL, zycSinkWrite, zycSinkSeek, zycSinkClose);
    if (f == NULL) free(s);
    return f;
}
#else
static ssize_t zycSinkWrite(void *ctx, const char *buf, size_t n) {
    return (ssize_t)zycSinkPut((ZycSink *)ctx, buf, (long)n);
}
static int zycSinkSeek(void *ctx, off64_t *off, int whence) {
    off64_t r = lseek(((ZycSink *)ctx)->fd, *off, whence);
    if (r < 0) return -1;
    *off = r;
    return 0;
}
static FILE *zycSinkOpen(ZycJob *job, int fd) {
    ZycSink *s = (ZycSink *)calloc(1, sizeof(ZycSink));
    FILE *f;
    cookie_io_functions_t io;
    if (s == NULL) return NULL;
    s->job = job;
    s->fd = fd;
    memset(&io, 0, sizeof(io));
    io.write = zycSinkWrite;
    io.seek = zycSinkSeek;
    io.close = zycSinkClose;
    f = fopencookie(s, "w", io);
    if (f == NULL) free(s);
    return f;
}
#endif

static pthread_mutex_t gRunLock = PTHREAD_MUTEX_INITIALIZER;
static ZycJob *gLastJob = NULL;         /* 当前作业（正常结束后清空） */

/* 超时被放弃、但线程可能仍在跑的作业。只保留引用供事后回收，
 * 绝不 free 正在执行的作业（worker 还会写 job->done / job->exitCode）。 */
#define ZYC_MAX_ABANDONED 3
static ZycJob *gAbandoned[ZYC_MAX_ABANDONED];
static int gAbandonedCount = 0;

/* 回收已经自己跑完的放弃作业；否则超时一次就永久不能再运行。 */
static void zycReapAbandoned(void) {
    int i = 0;
    while (i < gAbandonedCount) {
        if (atomic_load_explicit(&gAbandoned[i]->done, memory_order_acquire)) {
            free(gAbandoned[i]->src);
            free(gAbandoned[i]);
            gAbandoned[i] = gAbandoned[gAbandonedCount - 1];
            gAbandonedCount--;
        } else {
            i++;
        }
    }
}

/* 在 TMPDIR 下建一个唯一命名的临时文件；路径写回 pathBuf，失败返回 NULL。 */
static int zycTempFD(char *pathBuf, size_t cap, const char *tag) {
    const char *tmp = getenv("TMPDIR");
    if (tmp == NULL || *tmp == '\0') tmp = "/tmp";
    snprintf(pathBuf, cap, "%s/zyc_%s_XXXXXX", tmp, tag);
    return mkstemp(pathBuf);
}

/* 建一个带 8 MB 落盘上限的输出流 */
static FILE *zycOutFile(ZycJob *job, char *pathBuf, size_t cap, const char *tag) {
    int fd = zycTempFD(pathBuf, cap, tag);
    FILE *f;
    if (fd < 0) { pathBuf[0] = '\0'; return NULL; }
    f = zycSinkOpen(job, fd);
    if (f == NULL) { close(fd); unlink(pathBuf); pathBuf[0] = '\0'; }
    return f;
}

/* 读取运行输出文件；*ok 为 0 表示读取失败（与真正的空输出区分，A77）。 */
static char *zycReadFile(const char *path, int *ok) {
    FILE *f;
    long sz;
    char *buf;
    size_t rd;

    if (ok) *ok = 0;
    f = fopen(path, "rb");
    if (f == NULL) return NULL;
    if (fseek(f, 0, SEEK_END) != 0) { fclose(f); return NULL; }
    sz = ftell(f);
    if (sz < 0) { fclose(f); return NULL; }
    if (fseek(f, 0, SEEK_SET) != 0) { fclose(f); return NULL; }
    if (sz > ZYC_MAX_OUT) sz = ZYC_MAX_OUT;
    buf = (char *)malloc((size_t)sz + 64);
    if (buf == NULL) { fclose(f); return NULL; }
    rd = fread(buf, 1, (size_t)sz, f);
    if (ferror(f)) { free(buf); fclose(f); return NULL; }
    buf[rd] = '\0';
    fclose(f);
    if (rd >= (size_t)ZYC_MAX_OUT)
        strcat(buf, "\n…（输出过长，已截断）");
    if (ok) *ok = 1;
    return buf;
}

static void *zycWorker(void *arg) {
    ZycJob *job = (ZycJob *)arg;
    Picoc pc;

    zyc_heap_begin();   /* F-036：每次运行独立的堆预算 */
    PicocInitialize(&pc, ZYC_STACK_SIZE);
    /* 把本实例的全部标准流指到本任务私有文件（含解释程序可见的 stdin/stdout/stderr）。
       必须在 PicocParse 之前完成：库定义与用户代码的输出一律落入 job 文件。 */
    pc.CStdIn = job->fin;
    pc.CStdOut = job->fout;
    pc.CStdErr = job->ferr;
    pc.StdInValue = job->fin;
    pc.StdOutValue = job->fout;
    pc.StdErrValue = job->ferr;
    if (PicocPlatformSetExitPoint(&pc)) {
        /* 解释器报错 / exit()：longjmp 回到这里，错误文本已写入 job->fout */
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
    if (zyc_heap_exceeded()) {
        fprintf(job->ferr, "\n[runtime] 程序动态内存申请超过 32 MB 安全上限，超出部分的分配已失败。\n");
        fflush(job->ferr);
    }
    fflush(job->fout);
    fflush(job->ferr);
    PicocCleanup(&pc);
    fclose(job->fin);
    fclose(job->fout);
    fclose(job->ferr);
    atomic_store_explicit(&job->done, 1, memory_order_release);
    return NULL;
}

/* 放弃一个仍在运行的作业：detach + 记入遗留表 + 立即删掉三个临时文件。
 * 文件被 unlink 后 worker 继续写的是无名 inode（且有 8 MB 落盘上限），
 * 跑完 fclose 即彻底释放，不会影响下一次运行的新文件。
 * job 本体等 worker 结束后由 zycReapAbandoned 回收。 */
static void zycAbandon(ZycJob *job, pthread_t th) {
    pthread_detach(th);
    if (gAbandonedCount < ZYC_MAX_ABANDONED) gAbandoned[gAbandonedCount++] = job;
    gLastJob = NULL;
    if (job->inPath[0])  unlink(job->inPath);
    if (job->outPath[0]) unlink(job->outPath);
    if (job->errPath[0]) unlink(job->errPath);
}

ZycCResult zyc_run_c(const char *source, const char *stdinText, int timeoutMs) {
    ZycCResult r;
    ZycJob *job = NULL;
    pthread_t th;
    char *outText, *errText, *merged;
    size_t olen, elen;
    int waited = 0;
    int flooded = 0;
    int inFD;

    memset(&r, 0, sizeof(r));
    if (source == NULL || *source == '\0') {
        r.exitCode = -2;
        r.output = strdup("（源码为空）");
        return r;
    }
    if (timeoutMs <= 0) timeoutMs = 8000;

    pthread_mutex_lock(&gRunLock);
    zycReapAbandoned();
    if (gLastJob != NULL && !atomic_load_explicit(&gLastJob->done, memory_order_acquire)) {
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

    job = (ZycJob *)calloc(1, sizeof(ZycJob));
    if (job == NULL) {
        pthread_mutex_unlock(&gRunLock);
        r.exitCode = -2;
        r.output = strdup("内存不足");
        return r;
    }
    job->src = strdup(source);
    atomic_init(&job->done, 0);
    atomic_init(&job->outBytes, 0);

    /* 本任务私有的三标准流文件；不碰进程级 stdin/stdout/stderr */
    inFD = zycTempFD(job->inPath, sizeof(job->inPath), "in");
    job->fin = (inFD >= 0) ? fdopen(inFD, "w+") : NULL;
    if (job->fin == NULL) {
        if (inFD >= 0) { close(inFD); unlink(job->inPath); }
        job->inPath[0] = '\0';
    }
    job->fout = zycOutFile(job, job->outPath, sizeof(job->outPath), "out");
    job->ferr = zycOutFile(job, job->errPath, sizeof(job->errPath), "err");
    if (job->fin == NULL || job->fout == NULL || job->ferr == NULL) {
        if (job->fin)  { fclose(job->fin);  unlink(job->inPath); }
        if (job->fout) { fclose(job->fout); unlink(job->outPath); }
        if (job->ferr) { fclose(job->ferr); unlink(job->errPath); }
        free(job->src);
        free(job);
        pthread_mutex_unlock(&gRunLock);
        r.exitCode = -2;
        r.output = strdup("无法创建临时输入输出文件");
        return r;
    }
    if (stdinText != NULL && *stdinText != '\0') {
        // write 可能短写：循环写完 stdin，避免输入被截断（A76）。
        size_t total = strlen(stdinText), off = 0;
        while (off < total) {
            size_t w = fwrite(stdinText + off, 1, total - off, job->fin);
            if (w == 0) break;
            off += w;
        }
        if (off < total || fflush(job->fin) != 0) {
            fclose(job->fin); job->fin = NULL;
            fclose(job->fout); job->fout = NULL;
            fclose(job->ferr); job->ferr = NULL;
            unlink(job->inPath); unlink(job->outPath); unlink(job->errPath);
            free(job->src); free(job);
            gLastJob = NULL;
            pthread_mutex_unlock(&gRunLock);
            r.exitCode = -2;
            r.output = strdup("无法完整写入运行输入（标准输入），请检查设备存储后重试");
            return r;
        }
    }
    rewind(job->fin);
    gLastJob = job;

    if (pthread_create(&th, NULL, zycWorker, job) != 0) {
        fclose(job->fin);  unlink(job->inPath);
        fclose(job->fout); unlink(job->outPath);
        fclose(job->ferr); unlink(job->errPath);
        free(job->src);
        free(job);
        gLastJob = NULL;
        pthread_mutex_unlock(&gRunLock);
        r.exitCode = -2;
        r.output = strdup("无法创建解释线程");
        return r;
    }

    while (!atomic_load_explicit(&job->done, memory_order_acquire) && waited < timeoutMs) {
        usleep(20 * 1000);
        waited += 20;
        /* stdout 与 stderr 合计输出超过 8 MB 就判定输出洪水，立刻收手 */
        if (atomic_load_explicit(&job->outBytes, memory_order_relaxed) > ZYC_MAX_OUT_FILE) {
            flooded = 1;
            break;
        }
    }

    if (flooded) {
        zycAbandon(job, th);
        r.timedOut = 1;
        r.exitCode = -1;
        r.output = strdup("⏱ 运行已停止：程序输出超过 8 MB，疑似死循环或过量打印。\n"
                          "程序可能仍在后台运行；减少输出后可以直接再次点「测试运行」。");
        pthread_mutex_unlock(&gRunLock);
        return r;
    }

    if (!atomic_load_explicit(&job->done, memory_order_acquire)) {
        /* 超时：不做 pthread_cancel（可能打断 stdio 锁导致后续死锁），只 detach 并放弃。
           iOS 无法安全强杀线程；临时文件已 unlink，遗留线程的输出进不了任何新任务。 */
        zycAbandon(job, th);
        r.timedOut = 1;
        r.exitCode = -1;
        r.output = strdup("⏱ 运行超时：程序可能存在死循环或计算量过大，已停止等待。\n"
                          "程序可能仍在后台运行；修改代码后可以直接再次点「测试运行」。");
        pthread_mutex_unlock(&gRunLock);
        return r;
    }

    pthread_join(th, NULL);
    r.exitCode = job->exitCode;

    /* worker 已 fclose 三个文件；按路径读出内容后再删除 */
    {
        int outOk = 0, errOk = 0;
        outText = zycReadFile(job->outPath, &outOk);
        errText = zycReadFile(job->errPath, &errOk);
        if (!outOk || !errOk) {
            free(outText);
            free(errText);
            unlink(job->inPath);
            unlink(job->outPath);
            unlink(job->errPath);
            free(job->src);
            free(job);
            gLastJob = NULL;
            pthread_mutex_unlock(&gRunLock);
            r.exitCode = -2;
            r.timedOut = 0;
            r.output = strdup("读取程序运行结果失败：无法读取临时输出文件");
            return r;
        }
    }
    unlink(job->inPath);
    unlink(job->outPath);
    unlink(job->errPath);
    free(job->src);
    free(job);
    gLastJob = NULL;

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
