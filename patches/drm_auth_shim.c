#define _GNU_SOURCE
#include <execinfo.h>
#include <errno.h>
#include <stdio.h>
#include <unistd.h>

__attribute__((constructor))
static void shim_loaded(void) {
    FILE *f = fopen("/tmp/shim.log", "a");
    if (f != NULL) {
        fprintf(f, "SHIM LOADED pid=%d\n", (int)getpid());
        fflush(f);
        fsync(fileno(f));
        fclose(f);
    }
}

/* drm_magic_t is unsigned int; declare locally to avoid libdrm headers. */
int drmAuthMagic(int fd, unsigned int magic);
int drmAuthMagic(int fd, unsigned int magic) {
    void *bt[32];
    int n = backtrace(bt, 32);
    FILE *f = fopen("/tmp/shim.log", "a");
    if (f != NULL) {
        fprintf(f, "SHIM drmAuthMagic(fd=%d, magic=%u)\n", fd, magic);
        fflush(f);
        backtrace_symbols_fd(bt, n, fileno(f));
        fsync(fileno(f));
        fclose(f);
    }
    /* magic 0 is drmIsMaster()'s probe: answer like a healthy kernel. */
    if (magic == 0)
        return -EACCES;
    return 0; /* Pretend success for real auths. */
}
