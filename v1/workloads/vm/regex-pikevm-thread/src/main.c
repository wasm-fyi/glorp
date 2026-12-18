#include "pikevm.h"

static size_t cstr_len(const char *s) {
    size_t n = 0;
    while (s[n]) n++;
    return n;
}

static uint64_t hash_caps(uint64_t chk, const char *text, const int32_t *caps, uint32_t ngroups) {
    for (uint32_t g = 0; g < ngroups; g++) {
        int32_t s = caps[g * 2];
        int32_t e = caps[g * 2 + 1];
        chk = glorp_fnv1a64_u64(chk, (uint64_t)(uint32_t)s);
        chk = glorp_fnv1a64_u64(chk, (uint64_t)(uint32_t)e);
        if (s >= 0 && e >= s) {
            chk = glorp_fnv1a64_bytes(chk, text + s, (size_t)(e - s));
        }
    }
    return chk;
}

static void fmt_uint(char *dst, int *pos, uint32_t val, int width) {
    char tmp[16];
    int n = 0;
    if (val == 0) tmp[n++] = '0';
    else {
        while (val > 0) { tmp[n++] = (char)('0' + (val % 10)); val /= 10; }
    }
    while (n < width) tmp[n++] = '0';
    for (int i = n - 1; i >= 0; i--) dst[(*pos)++] = tmp[i];
}

static void append_str(char *dst, int *pos, const char *s) {
    while (*s) dst[(*pos)++] = *s++;
}

uint64_t benchmark(void) {
    glorp_heap_reset();
    uint64_t chk = glorp_fnv1a64_init();
    int32_t caps[NUM_SLOTS];
    uint64_t steps = 0;

    /* 1. Structured ISO-8601 log parser with 5 capturing groups */
    RegexProg *log_re = regex_compile("^(\\d{4}-\\d{2}-\\d{2})T(\\d{2}:\\d{2}:\\d{2})\\s+\\[(\\w+)\\]\\s+([a-zA-Z0-9_./-]+):\\s+(.*)$");
    if (!log_re) return 0xDEAD000400000001ULL;

    const char *levels[4] = {"INFO", "WARN", "ERROR", "DEBUG"};
    const char *mods[4]   = {"vm/gc", "net/http2", "db/wal", "auth/jwt"};
    char line[160];
    for (uint32_t i = 0; i < 48; i++) {
        int p = 0;
        fmt_uint(line, &p, 2026, 4); line[p++] = '-';
        fmt_uint(line, &p, 1 + (i % 12), 2); line[p++] = '-';
        fmt_uint(line, &p, 1 + ((i * 7) % 28), 2); line[p++] = 'T';
        fmt_uint(line, &p, (i * 5) % 24, 2); line[p++] = ':';
        fmt_uint(line, &p, (i * 13) % 60, 2); line[p++] = ':';
        fmt_uint(line, &p, (i * 19) % 60, 2);
        append_str(line, &p, " [");
        append_str(line, &p, levels[i & 3]);
        append_str(line, &p, "] ");
        append_str(line, &p, mods[(i >> 1) & 3]);
        append_str(line, &p, ": tx=");
        fmt_uint(line, &p, 1000 + i * 37, 1);
        append_str(line, &p, " status=ok");
        line[p] = '\0';

        int m = pikevm_exec(log_re, line, (size_t)p, 0, 1, caps, &steps);
        if (!m || caps[0] != 0 || caps[1] != p) return 0xDEAD000400000002ULL;
        chk = glorp_fnv1a64_u64(chk, steps);
        chk = hash_caps(chk, line, caps, log_re->num_groups);
    }
    regex_free(log_re);

    /* 2. URL parser with optional port & query captures */
    RegexProg *url_re = regex_compile("^([a-z]+)://([a-zA-Z0-9.-]+)(?::(\\d+))?(/[^\\s?#]*)?(?:\\?([^\\s#]*))?$");
    if (!url_re) return 0xDEAD000400000003ULL;
    const char *urls[6] = {
        "https://wasm.fyi:8443/v1/workloads/vm?sort=size",
        "http://localhost/index.html",
        "wss://stream.example.org:9000/events",
        "https://api.github.com/repos/wasmfyi/glorp",
        "ftp://files.internal:21/archive/build.tar.gz?raw=1",
        "https://bench.local/run?iter=100&tier=v1"
    };
    for (int i = 0; i < 6; i++) {
        size_t len = cstr_len(urls[i]);
        int m = pikevm_exec(url_re, urls[i], len, 0, 1, caps, &steps);
        if (!m) return 0xDEAD000400000004ULL;
        chk = glorp_fnv1a64_u64(chk, steps);
        chk = hash_caps(chk, urls[i], caps, url_re->num_groups);
    }
    regex_free(url_re);

    /* 3. Pathological ReDoS tests (must finish in linear time!) */
    RegexProg *redos1 = regex_compile("^(a+)+b$");
    RegexProg *redos2 = regex_compile("^a?a?a?a?a?a?a?a?a?a?a?a?a?a?a?a?a?a?a?a?a{20}$");
    if (!redos1 || !redos2) return 0xDEAD000400000005ULL;

    char evil[65];
    for (int i = 0; i < 40; i++) evil[i] = 'a';
    evil[40] = '\0';
    int m_no = pikevm_exec(redos1, evil, 40, 0, 1, caps, &steps);
    if (m_no != 0) return 0xDEAD000400000006ULL;
    chk = glorp_fnv1a64_u64(chk, steps);

    evil[40] = 'b'; evil[41] = '\0';
    int m_yes = pikevm_exec(redos1, evil, 41, 0, 1, caps, &steps);
    if (m_yes != 1 || caps[2] != 0 || caps[3] != 40) return 0xDEAD000400000007ULL;
    chk = glorp_fnv1a64_u64(chk, steps);

    int m_cox = pikevm_exec(redos2, evil, 40, 0, 1, caps, &steps);
    if (m_cox != 1) return 0xDEAD000400000008ULL;
    chk = glorp_fnv1a64_u64(chk, steps);
    regex_free(redos1);
    regex_free(redos2);

    /* 4. Unanchored multi-match key=value scanner over config stream */
    RegexProg *kv_re = regex_compile("([a-z_][a-z0-9_]*)\\s*=\\s*(-?\\d+|\"[^\"]*\")");
    if (!kv_re) return 0xDEAD000400000009ULL;
    const char *cfg = "tier=\"v1\" threads=4 opt=\"-Oz\", max_mem=65536, lto=0, name=\"pikevm\"";
    size_t cfg_len = cstr_len(cfg);
    size_t cursor = 0;
    int matches = 0;
    while (cursor < cfg_len) {
        int m = pikevm_exec(kv_re, cfg, cfg_len, cursor, 0, caps, &steps);
        if (!m) break;
        matches++;
        chk = glorp_fnv1a64_u64(chk, steps);
        chk = hash_caps(chk, cfg, caps, kv_re->num_groups);
        cursor = (caps[1] > (int32_t)cursor) ? (size_t)caps[1] : (cursor + 1);
    }
    if (matches != 6) return 0xDEAD00040000000AULL;
    chk = glorp_fnv1a64_u64(chk, (uint64_t)matches);
    regex_free(kv_re);

    return chk;
}
