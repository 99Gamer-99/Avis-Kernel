/* Included by Goose inside the generated translation unit. Use its runtime
 * declarations and versioned symbol directly, without linking a host OS. */
#if GS_NEED_THREADS || GS_MAX_STACKS != 0
#error "Avis requires single-threaded Goose with no dynamic data stacks"
#endif

extern GS_NORETURN void stop_boot(uint32_t code);

void gs_panic(const char *message) {
    (void)message;
    stop_boot(0xbad1);
}

/* Invalid slice bounds or coroutine state. */
void gs_abort(int err, const char *file, int line) {
    (void)err; (void)file; (void)line;
    stop_boot(0xbad4);
}

/* Generated result(frame) calls this if the task is still suspended. */
void gs_abort_msg(const uint8_t *msg, int64_t len, const char *file, int line) {
    (void)msg; (void)len; (void)file; (void)line;
    stop_boot(0xbad7);
}

void gs_idxfail(int64_t index, int64_t length, const char *file, int line) {
    (void)index; (void)length; (void)file; (void)line;
    stop_boot(0xbad2);
}

void gs_rt_start(int argc, char **argv, uint64_t reserve, uint64_t gap,
                 uint64_t budget, int64_t main_regions, int64_t worker_regions) {
    (void)argc; (void)argv; (void)reserve; (void)gap; (void)budget;
    if (main_regions || worker_regions) stop_boot(0xbad3);
}

/* Even with zero regions, goose_init requests one 128-byte descriptor
 * block. Service exactly that single request from BSS. There is no heap. */
void *aligned_alloc(size_t alignment, size_t size) {
    static _Alignas(128) uint8_t descriptor[128];
    static int claimed;
    if (claimed || alignment != 128 || size != sizeof descriptor) return NULL;
    claimed = 1;
    return descriptor;
}

void *memset(void *dest, int value, size_t length) {
    uint8_t *p = dest;
    for (size_t i = 0; i < length; i++) p[i] = (uint8_t)value;
    return dest;
}
