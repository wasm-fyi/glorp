#include <stdint.h>
#include <stddef.h>
#include <string.h>

#include "glorp_shim.h"
#include "xxhash.h"
#include "crle.h"

static void fill_rle_chunk(uint8_t *dst, uint32_t len, int kind, uint64_t seed) {
    uint64_t rng = seed;
    uint32_t pos = 0;
    while (pos < len) {
        uint64_t r = glorp_splitmix64(&rng);
        if (kind == 0 || (r & 3u) != 0) {
            /* Repeat run of 4..80 bytes */
            uint32_t run = 4u + (uint32_t)((r >> 4) % 77u);
            if (pos + run > len) run = len - pos;
            uint8_t val = (uint8_t)((r >> 16) & 0x1Fu);
            memset(dst + pos, val, run);
            pos += run;
        } else {
            /* Mixed literal bytes */
            uint32_t lit = 3u + (uint32_t)((r >> 12) % 19u);
            if (pos + lit > len) lit = len - pos;
            for (uint32_t k = 0; k < lit; k++) {
                dst[pos + k] = (uint8_t)(glorp_splitmix64(&rng) & 0xFFu);
            }
            pos += lit;
        }
    }
}

/* Tail-recursive C frame processor using Wasm 3.0 musttail */
static uint64_t process_frames_tail(int idx, int total, uint8_t *raw, uint8_t *enc, uint8_t *dec, uint64_t acc) {
    if (idx >= total) return acc;

    const uint32_t chunk_len = 4096u + (uint32_t)idx * 1024u;
    fill_rle_chunk(raw, chunk_len, idx & 1, 0xC41E0001ULL + (uint64_t)idx);

    size_t enc_len = crle_encode_frame(raw, chunk_len, enc, chunk_len * 2u + 64u);
    if (enc_len == 0) return 0xDEAD6001ULL;

    int32_t dec_len = crle_decode_chunk_exn(enc, (uint32_t)enc_len, dec, chunk_len);
    if (dec_len != (int32_t)chunk_len) return 0xDEAD6002ULL;

    if (memcmp(raw, dec, chunk_len) != 0) return 0xDEAD6003ULL;

    CrleHeader hdr;
    memcpy(&hdr, enc, sizeof(hdr));
    if (XXH32(dec, (size_t)dec_len, 0xC41E3201u) != hdr.xxh32) return 0xDEAD6004ULL;

    acc = glorp_fnv1a64_u64(acc, XXH64(enc, enc_len, 0xC41E6401ULL + (uint64_t)idx));
    acc = glorp_fnv1a64_u64(acc, (uint64_t)enc_len);
    acc = glorp_fnv1a64_u64(acc, (uint64_t)hdr.xxh32);

    __attribute__((musttail))
    return process_frames_tail(idx + 1, total, raw, enc, dec, acc);
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint8_t *raw = (uint8_t *)glorp_malloc(16384u);
    uint8_t *enc = (uint8_t *)glorp_malloc(32768u);
    uint8_t *dec = (uint8_t *)glorp_malloc(16384u);
    if (!raw || !enc || !dec) return 0xDEAD6000ULL;

    uint64_t acc = process_frames_tail(0, 6, raw, enc, dec, glorp_fnv1a64_init());
    if ((acc >> 32) == 0xDEADULL) return acc;

    /* Adversarial Wasm 3.0 exception tests */
    /* 1. Valid short frame to mutate */
    static const uint8_t sample[16] = {
        'A','A','A','A','A','A', 'B','C','D','E', 'Z','Z','Z','Z','Z','Z'
    };
    size_t flen = crle_encode_frame(sample, sizeof(sample), enc, 256u);

    /* 1a. Truncated repeat/literal run mid-frame => must throw $tag_truncated (< -10000 && > -20000) */
    int32_t e_trunc = crle_decode_chunk_exn(enc, (uint32_t)(flen - 1u), dec, 64u);
    if (e_trunc > -10000 || e_trunc <= -20000) return 0xDEAD6010ULL;

    /* 1b. Output-buffer overrun during packet expansion => must throw $tag_overrun (<= -20000 && > -30000) */
    CrleHeader bad_hdr;
    memcpy(&bad_hdr, enc, sizeof(bad_hdr));
    bad_hdr.raw_len = 8u; /* Claim raw_len=8 <= cap=8, but packets expand to 16 bytes! */
    memcpy(enc, &bad_hdr, sizeof(bad_hdr));
    int32_t e_over = crle_decode_chunk_exn(enc, (uint32_t)flen, dec, 8u);
    if (e_over > -20000 || e_over <= -30000) return 0xDEAD6011ULL;

    /* 1c. Bad frame magic => must throw $tag_bad_header (<= -30000) */
    enc[0] ^= 0xFFu;
    int32_t e_hdr = crle_decode_chunk_exn(enc, (uint32_t)flen, dec, 64u);
    if (e_hdr > -30000) return 0xDEAD6012ULL;

    acc = glorp_fnv1a64_u64(acc, (uint64_t)(uint32_t)e_trunc);
    acc = glorp_fnv1a64_u64(acc, (uint64_t)(uint32_t)e_over);
    acc = glorp_fnv1a64_u64(acc, (uint64_t)(uint32_t)e_hdr);

    return acc;
}
