/* Bounded decoder used only in the isolated history reader. No named decoded files. */
#include "zstddeclib.c"
#include <unistd.h>
#include <errno.h>
#include <time.h>

/* 0 success, 1 invalid/truncated/unsupported, 2 resource limit, 3 I/O failure. */
int codexu_decode_zstd(int input, int output) {
    ZSTD_DStream *stream = ZSTD_createDStream();
    if (!stream) return 2;
    size_t status = ZSTD_DCtx_setParameter(stream, ZSTD_d_windowLogMax, 26);
    unsigned char in[65536], out[65536];
    unsigned long long total = 0;
    int result = 0, saw_frame = 0;
    struct timespec started, now;
    clock_gettime(CLOCK_MONOTONIC, &started);
    if (ZSTD_isError(status)) { ZSTD_freeDStream(stream); return 2; }
    for (;;) {
        ssize_t count = read(input, in, sizeof(in));
        if (count < 0) { if (errno == EINTR) continue; result = 3; break; }
        if (!count) { if (!saw_frame || status != 0) result = 1; break; }
        ZSTD_inBuffer source = {in, (size_t)count, 0};
        size_t produced;
        do {
            ZSTD_outBuffer destination = {out, sizeof(out), 0};
            size_t before = source.pos;
            status = ZSTD_decompressStream(stream, &destination, &source);
            if (ZSTD_isError(status)) { result = 1; goto finish; }
            if (status == 0) saw_frame = 1;
            total += destination.pos;
            clock_gettime(CLOCK_MONOTONIC, &now);
            if (total > 1024ULL*1024*1024 || now.tv_sec-started.tv_sec >= 4) { result = 2; goto finish; }
            for (size_t offset = 0; offset < destination.pos;) {
                ssize_t written = write(output, out+offset, destination.pos-offset);
                if (written < 0 && errno == EINTR) continue;
                if (written <= 0) { result = 3; goto finish; }
                offset += (size_t)written;
            }
            produced = destination.pos;
            if (before == source.pos && produced == 0) {
                if (source.pos == source.size) break;
                result = 1; goto finish;
            }
        } while (source.pos < source.size || (produced == sizeof(out) && status != 0));
    }
finish:
    ZSTD_freeDStream(stream);
    return result;
}
