#include "ini_codec.h"
#include "glorp_shim.h"
#include <string.h>

#define OUT_CAP 65536
static char g_buf_a[OUT_CAP];
static char g_buf_b[OUT_CAP];

static const char *SYSTEMD_SAMPLE =
    "# Core telemetry service unit\n"
    "[Unit]\n"
    "Description=Telemetry \\; Ingestion Daemon\n"
    "After=network-online.target \\\n"
    "    time-sync.target\n"
    "\n"
    "[Service]\n"
    "; Restart policy with backoff\n"
    "ExecStart=\"/usr/local/bin/ingest --mode=prod\\n--tag=\\\"alpha\\\"\"\n"
    "RestartSec=5 # seconds\n"
    "Environment=\"RUST_LOG=info\\tPORT=8080\"\n"
    "\n"
    "[Install]\n"
    "WantedBy=multi-user.target\n";

static void gen_token(uint64_t *rng, char *dst, size_t min_len, size_t max_len) {
    size_t len = min_len + (size_t)(glorp_splitmix64(rng) % (uint64_t)(max_len - min_len + 1));
    for (size_t i = 0; i < len; i++) {
        uint64_t r = glorp_splitmix64(rng);
        dst[i] = (char)('a' + (r % 26));
    }
    dst[len] = '\0';
}

static void gen_value(uint64_t *rng, char *dst, size_t len) {
    for (size_t i = 0; i < len; i++) {
        uint64_t r = glorp_splitmix64(rng);
        uint32_t sel = (uint32_t)(r & 0x1f);
        if (sel == 0) dst[i] = '\n';
        else if (sel == 1) dst[i] = '\t';
        else if (sel == 2) dst[i] = '"';
        else if (sel == 3) dst[i] = '\\';
        else if (sel == 4) dst[i] = ';';
        else if (sel < 10 && i > 0 && i + 1 < len) dst[i] = ' ';
        else dst[i] = (char)('a' + ((r >> 8) % 26));
    }
    dst[len] = '\0';
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    /* Phase 1: Parse systemd unit fixture, serialize canonically, and verify round-trip */
    IniDoc fixture;
    if (!ini_parse(&fixture, SYSTEMD_SAMPLE, strlen(SYSTEMD_SAMPLE))) {
        return 0xDEAD0001ULL;
    }
    if (fixture.section_count != 3) return 0xDEAD0002ULL;

    IniEmitOpts systemd_opts = { true, true, true, true, 48 };
    size_t len_fix = 0;
    if (!ini_serialize(&fixture, &systemd_opts, g_buf_a, OUT_CAP, &len_fix)) {
        return 0xDEAD0003ULL;
    }

    IniDoc fixture_rt;
    if (!ini_parse(&fixture_rt, g_buf_a, len_fix)) {
        return 0xDEAD0004ULL;
    }
    size_t len_fix2 = 0;
    if (!ini_serialize(&fixture_rt, &systemd_opts, g_buf_b, OUT_CAP, &len_fix2)) {
        return 0xDEAD0005ULL;
    }
    if (len_fix != len_fix2 || memcmp(g_buf_a, g_buf_b, len_fix) != 0) {
        return 0xDEAD0006ULL;
    }

    uint64_t checksum = glorp_fnv1a64_bytes(glorp_fnv1a64_init(), g_buf_a, len_fix);
    uint64_t rng = 0x494e495f53454354ULL; /* "INI_SECT" */

    /* Phase 2: Synthetic grouped INI workloads with deterministic ordering & escaping */
    char sec_buf[32], key_buf[32], val_buf[256], cmt_buf[48], icmt_buf[32];
    for (int round = 0; round < 20; round++) {
        glorp_heap_reset();
        IniDoc doc;
        ini_doc_init(&doc);

        /* Pre-section global entries */
        for (int g = 0; g < 3; g++) {
            gen_token(&rng, key_buf, 5, 10);
            gen_value(&rng, val_buf, 12 + (size_t)(glorp_splitmix64(&rng) % 24));
            if (!ini_set(&doc, "", key_buf, val_buf, NULL, NULL)) return 0xDEAD0007ULL;
        }

        /* 6 named sections with 5..8 entries each, including duplicate-section merges */
        for (int s = 0; s < 6; s++) {
            gen_token(&rng, sec_buf, 5, 12);
            for (int k = 0; k < 6; k++) {
                gen_token(&rng, key_buf, 4, 12);
                size_t vlen = 16 + (size_t)(glorp_splitmix64(&rng) % 120);
                gen_value(&rng, val_buf, vlen);

                const char *cmt = NULL;
                const char *icmt = NULL;
                if ((k & 1) == 0) {
                    cmt_buf[0] = '#';
                    cmt_buf[1] = ' ';
                    gen_token(&rng, cmt_buf + 2, 6, 16);
                    cmt = cmt_buf;
                }
                if (k == 2) {
                    icmt_buf[0] = ';';
                    icmt_buf[1] = ' ';
                    gen_token(&rng, icmt_buf + 2, 4, 10);
                    icmt = icmt_buf;
                }
                if (!ini_set(&doc, sec_buf, key_buf, val_buf, cmt, icmt)) return 0xDEAD0008ULL;
            }
        }

        IniEmitOpts opts = { (round & 1) != 0, true, true, true, 56 };
        size_t len_a = 0;
        if (!ini_serialize(&doc, &opts, g_buf_a, OUT_CAP, &len_a)) return 0xDEAD0009ULL;
        checksum = glorp_fnv1a64_bytes(checksum, g_buf_a, len_a);

        IniDoc dec;
        if (!ini_parse(&dec, g_buf_a, len_a)) return 0xDEAD000aULL;

        size_t len_b = 0;
        if (!ini_serialize(&dec, &opts, g_buf_b, OUT_CAP, &len_b)) return 0xDEAD000bULL;
        if (len_a != len_b || memcmp(g_buf_a, g_buf_b, len_a) != 0) return 0xDEAD000cULL;

        IniDoc dec2;
        if (!ini_parse(&dec2, g_buf_b, len_b)) return 0xDEAD000dULL;
        if (!ini_docs_equal(&dec, &dec2)) return 0xDEAD000eULL;

        checksum = ini_hash_doc(checksum, &dec);
    }

    return checksum;
}
