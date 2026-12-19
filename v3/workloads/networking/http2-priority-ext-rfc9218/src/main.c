#include "rfc9218.h"
#include "glorp_shim.h"
#define XXH_INLINE_ALL
#include "xxhash.h"
#include <stdio.h>
#include <string.h>

static void build_priority_update_frame(uint8_t *out, size_t *out_len, uint32_t sid, const char *sf_val) {
    size_t vlen = strlen(sf_val);
    uint32_t plen = (uint32_t)(4 + vlen);
    out[0] = (uint8_t)((plen >> 16) & 0xFF);
    out[1] = (uint8_t)((plen >> 8) & 0xFF);
    out[2] = (uint8_t)(plen & 0xFF);
    out[3] = 0x10u; /* PRIORITY_UPDATE */
    out[4] = 0;
    out[5] = 0; out[6] = 0; out[7] = 0; out[8] = 0;
    out[9]  = (uint8_t)((sid >> 24) & 0x7F);
    out[10] = (uint8_t)((sid >> 16) & 0xFF);
    out[11] = (uint8_t)((sid >> 8) & 0xFF);
    out[12] = (uint8_t)(sid & 0xFF);
    memcpy(out + 13, sf_val, vlen);
    *out_len = 9 + plen;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    static const char *const prio_headers[10] = {
        "u=0",
        "u=1, i",
        "u=2, i=?1",
        "u=3",
        "u=3, i",
        "u=4, i=?0",
        "u=5, i",
        "u=6",
        "u=7, i",
        "u=2, foo=bar;baz=1, i",
    };

    Rfc9218Scheduler *sched = (Rfc9218Scheduler *)glorp_malloc(sizeof(Rfc9218Scheduler));
    rfc9218_scheduler_init(sched);

    char req_buf[256];
    for (uint32_t k = 0; k < 48; k++) {
        uint32_t sid = 1u + k * 2u;
        const char *ph = prio_headers[k % 10];
        int n = snprintf(
            req_buf, sizeof(req_buf),
            "GET /asset/%u HTTP/1.1\r\nHost: cdn.example.org\r\nPriority: %s\r\nAccept: */*\r\n\r\n",
            sid, ph
        );
        int32_t body_bytes = (int32_t)(2048 + ((k * 1337u) % 16384u));
        uint32_t weight = 1u + (k & 3u);
        rfc9218_add_request(sched, sid, req_buf, (size_t)n, body_bytes, weight);
    }

    uint64_t acc = glorp_fnv1a64_init();
    acc = glorp_fnv1a64_u64(acc, rfc9218_step_schedule(sched, 40));

    /* Apply mid-flight RFC 9218 PRIORITY_UPDATE reprioritization frames */
    uint8_t frame[64];
    size_t flen = 0;
    build_priority_update_frame(frame, &flen, 19, "u=0, i=?0");
    rfc9218_apply_priority_update(sched, frame, flen);
    build_priority_update_frame(frame, &flen, 37, "u=1, i");
    rfc9218_apply_priority_update(sched, frame, flen);
    build_priority_update_frame(frame, &flen, 55, "u=2, i");
    rfc9218_apply_priority_update(sched, frame, flen);

    /* Drain remaining streams */
    acc = glorp_fnv1a64_u64(acc, rfc9218_step_schedule(sched, 2000));

    uint64_t stream_hash = XXH64(sched->streams, sizeof(HttpStream) * sched->stream_count, acc);
    return glorp_fnv1a64_u64(acc, stream_hash);
}
