#include <stdint.h>
#include <string.h>
#include "glorp_shim.h"
#include "leb128.h"
#include "wasm_decode.h"
#include "corpus.h"
#include "xxhash.h"

static uint64_t g_rng = 0x736f6d6570736575ULL;

static uint64_t next_rand(void) {
    g_rng += 0x9e3779b97f4a7c15ULL;
    uint64_t z = g_rng;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9ULL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebULL;
    return z ^ (z >> 31);
}

static uint64_t verify_leb128_kats(void) {
    XXH64_state_t *xh = XXH64_createState();
    XXH64_reset(xh, 0x1122334455667788ULL);
    ByteCursor c;

    /* 1. Valid max u32 (0xFFFFFFFF) in 5 bytes */
    static const uint8_t max_u32[5] = {0xff, 0xff, 0xff, 0xff, 0x0f};
    uint32_t u32v = 0;
    cursor_init(&c, max_u32, sizeof(max_u32));
    if (leb_read_u32(&c, &u32v) != LEB_OK || u32v != 0xffffffffu) return 0;
    XXH64_update(xh, &u32v, sizeof(u32v));

    /* 2. Invalid u32 5th byte overflow bits (0x10 in 5th byte) */
    static const uint8_t bad_u32_bits[5] = {0x80, 0x80, 0x80, 0x80, 0x10};
    cursor_init(&c, bad_u32_bits, sizeof(bad_u32_bits));
    if (leb_read_u32(&c, &u32v) != LEB_ERR_OVERFLOW_BITS) return 0;

    /* 3. Invalid 6-byte overlong u32 */
    static const uint8_t bad_u32_len[6] = {0x80, 0x80, 0x80, 0x80, 0x80, 0x00};
    cursor_init(&c, bad_u32_len, sizeof(bad_u32_len));
    if (leb_read_u32(&c, &u32v) != LEB_ERR_TOO_LONG) return 0;

    /* 4. Valid INT32_MIN (-2147483648) and INT32_MAX (2147483647) */
    static const uint8_t min_s32[5] = {0x80, 0x80, 0x80, 0x80, 0x78};
    static const uint8_t max_s32[5] = {0xff, 0xff, 0xff, 0xff, 0x07};
    int32_t s32v = 0;
    cursor_init(&c, min_s32, sizeof(min_s32));
    if (leb_read_s32(&c, &s32v) != LEB_OK || s32v != (-2147483647 - 1)) return 0;
    XXH64_update(xh, &s32v, sizeof(s32v));
    cursor_init(&c, max_s32, sizeof(max_s32));
    if (leb_read_s32(&c, &s32v) != LEB_OK || s32v != 2147483647) return 0;
    XXH64_update(xh, &s32v, sizeof(s32v));

    /* 5. Invalid varsint32 5th byte sign mismatch (0x08 without 0x70 sign bits) */
    static const uint8_t bad_s32_bits[5] = {0x80, 0x80, 0x80, 0x80, 0x08};
    cursor_init(&c, bad_s32_bits, sizeof(bad_s32_bits));
    if (leb_read_s32(&c, &s32v) != LEB_ERR_OVERFLOW_BITS) return 0;

    /* 6. Valid INT64_MIN and invalid 10th byte varsint64 */
    static const uint8_t min_s64[10] = {0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x7f};
    static const uint8_t bad_s64[10] = {0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x02};
    int64_t s64v = 0;
    cursor_init(&c, min_s64, sizeof(min_s64));
    if (leb_read_s64(&c, &s64v) != LEB_OK || s64v != (-9223372036854775807LL - 1)) return 0;
    XXH64_update(xh, &s64v, sizeof(s64v));
    cursor_init(&c, bad_s64, sizeof(bad_s64));
    if (leb_read_s64(&c, &s64v) != LEB_ERR_OVERFLOW_BITS) return 0;

    uint64_t d = XXH64_digest(xh);
    XXH64_freeState(xh);
    return d;
}

static uint64_t verify_module_kats(uint8_t *scratch, size_t cap) {
    DecodedModuleSummary sum;
    uint64_t acc = 0x9e3779b97f4a7c15ULL;

    /* Valid modules */
    size_t len_fib = build_valid_module_fib(scratch, cap);
    if (wasm_decode_module(scratch, len_fib, &sum) != WDEC_OK) return 0;
    if (sum.type_count != 1 || sum.func_count != 1 || sum.code_count != 1 || sum.export_count != 1) return 0;
    acc ^= sum.structural_hash;

    size_t len_full = build_valid_module_full_sections(scratch, cap);
    if (wasm_decode_module(scratch, len_full, &sum) != WDEC_OK) return 0;
    if (sum.custom_section_count != 2 || sum.section_count != 13 || !sum.has_start) return 0;
    acc = (acc * 1099511628211ULL) ^ sum.structural_hash;

    size_t len_pad = build_valid_module_padded_leb(scratch, cap);
    if (wasm_decode_module(scratch, len_pad, &sum) != WDEC_OK) return 0;
    if (sum.padded_leb_count < 6) return 0;
    acc = (acc * 1099511628211ULL) ^ sum.structural_hash;

    size_t len_ctrl = build_valid_module_nested_ctrl(scratch, cap);
    if (wasm_decode_module(scratch, len_ctrl, &sum) != WDEC_OK) return 0;
    acc = (acc * 1099511628211ULL) ^ sum.structural_hash;

    /* Negative KATs */
    /* 1. Bad magic */
    static const uint8_t bad_magic[8] = {0x00, 0x61, 0x73, 0x6e, 0x01, 0x00, 0x00, 0x00};
    if (wasm_decode_module(bad_magic, 8, &sum) != WDEC_ERR_BAD_MAGIC) return 0;

    /* 2. Bad version */
    static const uint8_t bad_ver[8] = {0x00, 0x61, 0x73, 0x6d, 0x02, 0x00, 0x00, 0x00};
    if (wasm_decode_module(bad_ver, 8, &sum) != WDEC_ERR_BAD_VERSION) return 0;

    /* 3. Out-of-order section (Function=3 before Type=1) */
    static const uint8_t bad_order[] = {
        0x00, 0x61, 0x73, 0x6d, 0x01, 0x00, 0x00, 0x00,
        0x03, 0x01, 0x00,
        0x01, 0x01, 0x00
    };
    if (wasm_decode_module(bad_order, sizeof(bad_order), &sum) != WDEC_ERR_SECTION_ORDER) return 0;

    /* 4. Duplicate Type section */
    static const uint8_t bad_dup[] = {
        0x00, 0x61, 0x73, 0x6d, 0x01, 0x00, 0x00, 0x00,
        0x01, 0x01, 0x00,
        0x01, 0x01, 0x00
    };
    if (wasm_decode_module(bad_dup, sizeof(bad_dup), &sum) != WDEC_ERR_SECTION_DUPLICATE) return 0;

    /* 5. Invalid section ID 12 (DataCount is Wasm 2.0, forbidden in Wasm 1.0!) */
    static const uint8_t bad_sec12[] = {
        0x00, 0x61, 0x73, 0x6d, 0x01, 0x00, 0x00, 0x00,
        0x0c, 0x01, 0x00
    };
    if (wasm_decode_module(bad_sec12, sizeof(bad_sec12), &sum) != WDEC_ERR_BAD_SECTION_ID) return 0;

    /* 6. Code count != Func count */
    static const uint8_t bad_code_cnt[] = {
        0x00, 0x61, 0x73, 0x6d, 0x01, 0x00, 0x00, 0x00,
        0x01, 0x04, 0x01, 0x60, 0x00, 0x00,
        0x03, 0x02, 0x01, 0x00
    };
    if (wasm_decode_module(bad_code_cnt, sizeof(bad_code_cnt), &sum) != WDEC_ERR_CODE_FUNC_MISMATCH) return 0;

    /* 7. Invalid UTF-8 in export name */
    static const uint8_t bad_utf8[] = {
        0x00, 0x61, 0x73, 0x6d, 0x01, 0x00, 0x00, 0x00,
        0x07, 0x05, 0x01, 0x02, 0xff, 0xfe, 0x00
    };
    if (wasm_decode_module(bad_utf8, sizeof(bad_utf8), &sum) != WDEC_ERR_BAD_UTF8) return 0;

    return acc;
}

uint64_t benchmark(void) {
    glorp_heap_reset();
    g_rng = 0x736f6d6570736575ULL;

    uint64_t leb_kat = verify_leb128_kats();
    if (leb_kat == 0) return 0xDEAD0001ULL;

    const size_t CAP = 8192;
    uint8_t *base_mods[4];
    size_t base_lens[4];
    for (int i = 0; i < 4; i++) {
        base_mods[i] = (uint8_t *)glorp_malloc(CAP);
    }
    base_lens[0] = build_valid_module_fib(base_mods[0], CAP);
    base_lens[1] = build_valid_module_full_sections(base_mods[1], CAP);
    base_lens[2] = build_valid_module_padded_leb(base_mods[2], CAP);
    base_lens[3] = build_valid_module_nested_ctrl(base_mods[3], CAP);

    uint8_t *work = (uint8_t *)glorp_malloc(CAP);
    uint64_t mod_kat = verify_module_kats(work, CAP);
    if (mod_kat == 0) return 0xDEAD0002ULL;

    XXH64_state_t *xh = XXH64_createState();
    XXH64_reset(xh, leb_kat ^ mod_kat);

    DecodedModuleSummary sum;
    for (uint32_t round = 0; round < 96; round++) {
        uint32_t idx = round & 3u;
        size_t len = base_lens[idx];
        memcpy(work, base_mods[idx], len);

        uint32_t mode = round % 6u;
        if (mode == 0) {
            /* Clean decode */
        } else if (mode == 1) {
            /* Truncate at deterministic offset */
            len = 8 + (size_t)(next_rand() % (len - 8));
        } else if (mode == 2) {
            /* Flip 1..3 bytes in payload */
            uint32_t flips = 1u + (uint32_t)(next_rand() % 3u);
            for (uint32_t f = 0; f < flips; f++) {
                size_t pos = 8 + (size_t)(next_rand() % (len - 8));
                work[pos] ^= (uint8_t)(1u + (next_rand() & 0xfeULL));
            }
        } else if (mode == 3) {
            /* Inject valid custom section at end */
            WasmBuf wb;
            wbuf_init(&wb, work, CAP);
            wb.len = len;
            uint8_t payload[48];
            payload[0] = 6;
            memcpy(payload + 1, "debug0", 6);
            for (int k = 7; k < 48; k++) payload[k] = (uint8_t)(round + k);
            wbuf_push_section(&wb, 0, payload, 48, (round & 1u) ? 5 : 0);
            len = wb.len;
        } else if (mode == 4) {
            /* Corrupt section ID to test order/duplicate/range checks */
            if (len > 9) work[8] = (uint8_t)(1 + (next_rand() % 14));
        } else {
            /* Corrupt LEB128 continuation bit in section header */
            if (len > 12) work[9] |= 0x80u;
        }

        WasmDecodeStatus st = wasm_decode_module(work, len, &sum);
        uint32_t st_u32 = (uint32_t)st;
        XXH64_update(xh, &st_u32, sizeof(st_u32));
        XXH64_update(xh, &sum.section_count, sizeof(sum.section_count));
        XXH64_update(xh, &sum.seen_mask, sizeof(sum.seen_mask));
        XXH64_update(xh, &sum.total_instrs, sizeof(sum.total_instrs));
        XXH64_update(xh, &sum.padded_leb_count, sizeof(sum.padded_leb_count));
        XXH64_update(xh, &sum.error_offset, sizeof(sum.error_offset));
        XXH64_update(xh, &sum.structural_hash, sizeof(sum.structural_hash));
    }

    uint64_t digest = XXH64_digest(xh);
    XXH64_freeState(xh);
    return digest;
}
