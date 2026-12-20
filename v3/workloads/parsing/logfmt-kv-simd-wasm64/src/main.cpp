#include "logfmt.hpp"
#include "xxhash.h"

static uint32_t append_str(char *dst, uint32_t pos, uint32_t cap, const char *s) {
    uint32_t n = (uint32_t)strlen(s);
    if (pos + n > cap) return pos;
    memcpy(dst + pos, s, n);
    return pos + n;
}

static uint32_t append_u32(char *dst, uint32_t pos, uint32_t cap, uint32_t v) {
    char tmp[16];
    int n = 0;
    if (v == 0) tmp[n++] = '0';
    else {
        while (v > 0) { tmp[n++] = (char)('0' + (v % 10)); v /= 10; }
    }
    for (int i = n - 1; i >= 0 && pos < cap; i--) dst[pos++] = tmp[i];
    return pos;
}

static uint32_t build_log_corpus(char *buf, uint32_t cap) {
    static const char *levels[] = { "info", "warn", "error", "debug" };
    static const char *methods[] = { "GET", "POST", "PUT", "DELETE" };
    static const char *paths[] = {
        "/api/v2/checkout",
        "/api/v2/users/profile",
        "/healthz",
        "/internal/grpc/OrderService.Commit"
    };
    static const char *msgs[] = {
        "\"request completed cleanly\"",
        "\"upstream \\\"payment-core\\\" returned status=502\"",
        "\"retrying idempotent batch\\\\shard-04 after 25ms\"",
        "\"cache miss for tenant=acme_corp; falling back to primary\""
    };

    uint32_t pos = 0;
    uint64_t rng = 0x4C4F47464D543634ULL;
    for (uint32_t i = 0; i < 320; i++) {
        uint64_t r = glorp_splitmix64(&rng);
        pos = append_str(buf, pos, cap, "ts=2026-12-18T08:15:");
        pos = append_u32(buf, pos, cap, 10 + (uint32_t)(r % 50));
        pos = append_str(buf, pos, cap, "Z level=");
        pos = append_str(buf, pos, cap, levels[r & 3]);
        pos = append_str(buf, pos, cap, " method=");
        pos = append_str(buf, pos, cap, methods[(r >> 2) & 3]);
        pos = append_str(buf, pos, cap, " path=");
        pos = append_str(buf, pos, cap, paths[(r >> 4) & 3]);
        pos = append_str(buf, pos, cap, " status=");
        pos = append_u32(buf, pos, cap, ((r & 7) == 2) ? 502u : 200u);
        pos = append_str(buf, pos, cap, " dur_us=");
        pos = append_u32(buf, pos, cap, 120u + (uint32_t)((r >> 8) % 9500u));
        pos = append_str(buf, pos, cap, " msg=");
        pos = append_str(buf, pos, cap, msgs[(r >> 6) & 3]);
        if ((i & 7) == 3) pos = append_str(buf, pos, cap, " dry_run err=");
        pos = append_str(buf, pos, cap, "\n");
    }
    return pos;
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    const uint32_t CORPUS_CAP = 131072;
    char *corpus = (char *)glorp_malloc(CORPUS_CAP);
    uint32_t corpus_len = build_log_corpus(corpus, CORPUS_CAP);

    uint64_t h = 14695981039346656037ULL;
    for (uint32_t pass = 0; pass < 8; pass++) {
        LogfmtParser parser{};
        logfmt_init(&parser, 4096, 65536);
        logfmt_parse(&parser, corpus, corpus_len);

        h = XXH64(&parser.span_cnt, sizeof(parser.span_cnt), h);
        h = XXH64(&parser.line_cnt, sizeof(parser.line_cnt), h);
        h = XXH64(&parser.errors, sizeof(parser.errors), h);

        for (uint32_t i = 0; i < parser.span_cnt; i++) {
            const KvSpan &sp = parser.spans[i];
            h = XXH64(corpus + sp.key_off, sp.key_len, h);
            if (sp.has_val) {
                const char *vp = sp.quoted ? (parser.unesc_buf + sp.val_off) : (corpus + sp.val_off);
                h = XXH64(vp, sp.val_len, h);
            }
            uint32_t meta_bits = (sp.line_no << 4) | (sp.has_val << 0) | (sp.quoted << 1) | (sp.unescaped << 2);
            h = XXH64(&meta_bits, sizeof(meta_bits), h);
        }
    }
    return h;
}
