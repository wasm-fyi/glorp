#include "paq8.h"
#include "xxhash.h"
#include <string.h>

#define BLOCK0_LEN 3072
#define BLOCK1_LEN 3072
#define BLOCK2_LEN 2048
#define MAX_BLOCK_LEN 3072
#define MAX_COMP_LEN  4096

static void append_str(uint8_t *dst, size_t cap, size_t *pos, const char *s) {
    while (*s && *pos < cap) {
        dst[(*pos)++] = (uint8_t)(*s++);
    }
}

static void append_u32(uint8_t *dst, size_t cap, size_t *pos, uint32_t v) {
    char tmp[12];
    int n = 0;
    if (v == 0) {
        tmp[n++] = '0';
    } else {
        while (v > 0) {
            tmp[n++] = (char)('0' + (v % 10U));
            v /= 10U;
        }
    }
    while (n > 0 && *pos < cap) {
        dst[(*pos)++] = (uint8_t)tmp[--n];
    }
}

/* Block 0: Structured C/JSON source & API log (exercises WordModel, Order-N, MatchModel) */
static void gen_block0_text(uint8_t *buf, size_t len) {
    static const char *const kNodes[4] = { "mixer-a", "mixer-b", "sse-stage", "arith-coder" };
    static const char *const kOps[4] = { "predict_bit", "update_weights", "squash_logit", "normalize_range" };
    uint64_t rng = 0x504151385F545854ULL;
    size_t p = 0;
    uint32_t seq = 1;
    while (p < len) {
        uint64_t r = glorp_splitmix64(&rng);
        append_str(buf, len, &p, "{\"seq\":");
        append_u32(buf, len, &p, seq++);
        append_str(buf, len, &p, ",\"node\":\"");
        append_str(buf, len, &p, kNodes[r & 3U]);
        append_str(buf, len, &p, "\",\"op\":\"");
        append_str(buf, len, &p, kOps[(r >> 4) & 3U]);
        append_str(buf, len, &p, "\",\"ctx\":");
        append_u32(buf, len, &p, (uint32_t)((r >> 8) & 63U));
        append_str(buf, len, &p, ",\"prob\":");
        append_u32(buf, len, &p, (uint32_t)(1024U + ((r >> 16) & 2047U)));
        append_str(buf, len, &p, "}\n");
    }
}

/* Block 1: 32-byte periodic binary telemetry records (exercises RecordModel + SparseModel) */
static void gen_block1_records(uint8_t *buf, size_t len) {
    uint64_t rng = 0x504151385F524543ULL;
    int32_t v0 = 4096;
    int32_t v1 = -1200;
    for (size_t off = 0; off + 32 <= len; off += 32) {
        uint64_t r = glorp_splitmix64(&rng);
        uint32_t rec_id = (uint32_t)(off / 32);
        v0 += (int32_t)(r & 7U) - 3;
        v1 += (int32_t)((r >> 4) & 15U) - 7;
        buf[off + 0] = 0xCA;
        buf[off + 1] = 0xFE;
        buf[off + 2] = (uint8_t)(rec_id & 0x07U);
        buf[off + 3] = 0x80;
        memcpy(&buf[off + 4], &rec_id, 4);
        memcpy(&buf[off + 8], &v0, 4);
        memcpy(&buf[off + 12], &v1, 4);
        uint32_t flags = (rec_id & 3U) == 0U ? 0x00010001U : 0x00010000U;
        memcpy(&buf[off + 16], &flags, 4);
        memset(&buf[off + 20], (int)(0x30U + (rec_id & 3U)), 4);
        memcpy(&buf[off + 24], "PAQ8SIMD", 8);
    }
}

/* Block 2: Mixed run-length bursts, nibble-structured packets, and repeated templates */
static void gen_block2_mixed(uint8_t *buf, size_t len) {
    uint64_t rng = 0x504151385F4D4958ULL;
    size_t p = 0;
    uint32_t k = 0;
    while (p < len) {
        uint64_t r = glorp_splitmix64(&rng);
        if ((k & 3U) == 0U) {
            size_t run = 16U + (size_t)(r & 31U);
            if (p + run > len) run = len - p;
            memset(&buf[p], (int)(0x41U + (k & 7U)), run);
            p += run;
        } else if ((k & 3U) == 1U) {
            /* Nibble-structured sparse sequence */
            size_t cnt = 24U;
            if (p + cnt > len) cnt = len - p;
            for (size_t j = 0; j < cnt; j++) {
                buf[p + j] = (uint8_t)(((j & 3U) << 4) | ((r >> (j & 15U)) & 0x07U));
            }
            p += cnt;
        } else {
            static const char kTmpl[] = "LOGISTIC_MIXER_CONTEXT_UPDATE_OK;";
            size_t n = sizeof(kTmpl) - 1U;
            if (p + n > len) n = len - p;
            memcpy(&buf[p], kTmpl, n);
            p += n;
        }
        k++;
    }
}

__attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    glorp_heap_reset();

    Paq8Engine *engine = (Paq8Engine *)glorp_calloc(1, sizeof(Paq8Engine));
    uint8_t *raw = (uint8_t *)glorp_malloc(MAX_BLOCK_LEN);
    uint8_t *comp = (uint8_t *)glorp_malloc(MAX_COMP_LEN);
    uint8_t *dec = (uint8_t *)glorp_malloc(MAX_BLOCK_LEN);
    if (!engine || !raw || !comp || !dec || !paq_engine_alloc(engine)) {
        return 0xDEAD0001ULL;
    }

    const size_t block_lens[3] = { BLOCK0_LEN, BLOCK1_LEN, BLOCK2_LEN };
    uint64_t acc_hash = 0x5041513856335F30ULL;
    uint64_t total_raw = 0;
    uint64_t total_comp = 0;
    uint64_t total_dots = 0;

    for (int blk = 0; blk < 3; blk++) {
        size_t blen = block_lens[blk];
        if (blk == 0) gen_block0_text(raw, blen);
        else if (blk == 1) gen_block1_records(raw, blen);
        else gen_block2_mixed(raw, blen);

        memset(comp, 0, MAX_COMP_LEN);
        memset(dec, 0, blen);

        size_t clen = paq_compress_block(engine, raw, blen, comp, MAX_COMP_LEN);
        if (clen == 0 || clen >= blen) {
            return 0xDEAD0010ULL + (uint64_t)blk;
        }
        total_dots += engine->mixer.total_simd_dots;

        if (!paq_decompress_block(engine, comp, clen, dec, blen)) {
            return 0xDEAD0020ULL + (uint64_t)blk;
        }
        total_dots += engine->mixer.total_simd_dots;

        /* Verify 100% bit-exact lossless round-trip reconstruction */
        if (memcmp(raw, dec, blen) != 0) {
            return 0xDEAD0030ULL + (uint64_t)blk;
        }

        /* Hash compressed stream and decoded payload using vendored xxHash64 */
        uint64_t hc = XXH64(comp, clen, acc_hash ^ (uint64_t)blk);
        uint64_t hd = XXH64(dec, blen, hc);
        acc_hash = glorp_fnv1a64_u64(hd, (uint64_t)clen);
        total_raw += (uint64_t)blen;
        total_comp += (uint64_t)clen;
    }

    /* Require real high-ratio neural compression (< 50% of raw size across the 3 blocks) */
    if (total_comp * 2ULL >= total_raw) {
        return 0xDEAD0040ULL;
    }

    acc_hash = glorp_fnv1a64_u64(acc_hash, total_comp);
    acc_hash = glorp_fnv1a64_u64(acc_hash, total_dots);
    return acc_hash;
}
