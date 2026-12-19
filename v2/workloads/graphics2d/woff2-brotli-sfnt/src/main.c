#include "woff2_types.h"

/* Re-parse reconstructed SFNT glyf+loca to verify point-by-point integrity */
static uint64_t verify_reconstructed_sfnt(const uint8_t *sfnt, size_t sfnt_len, uint64_t h) {
    if (sfnt_len < 12) return 0xDEAD0001ULL;
    uint16_t num_tables = be16(sfnt + 4);
    const uint8_t *head = NULL, *maxp = NULL, *loca = NULL, *glyf = NULL;
    uint32_t loca_len = 0, glyf_len = 0;

    for (uint16_t i = 0; i < num_tables; i++) {
        size_t r = 12u + (size_t)i * 16u;
        uint32_t tag = be32(sfnt + r);
        uint32_t csum = be32(sfnt + r + 4);
        uint32_t off = be32(sfnt + r + 8);
        uint32_t len = be32(sfnt + r + 12);
        if (off + len > sfnt_len) return 0xDEAD0002ULL;

        uint32_t padded = (len + 3u) & ~3u;
        if (tag == TAG_HEAD) {
            head = sfnt + off;
        } else {
            uint32_t actual = sfnt_compute_checksum_simd(sfnt + off, padded);
            if (actual != csum) return 0xDEAD0003ULL;
        }
        if (tag == TAG_MAXP) maxp = sfnt + off;
        else if (tag == TAG_LOCA) { loca = sfnt + off; loca_len = len; }
        else if (tag == TAG_GLYF) { glyf = sfnt + off; glyf_len = len; }
        h = glorp_fnv1a64_u64(h, csum);
    }

    /* Whole-font OpenType checksum MUST equal 0xB1B0AFBA */
    uint32_t whole = sfnt_compute_checksum_simd(sfnt, sfnt_len);
    if (whole != SFNT_CHECKSUM_MAGIC) return 0xDEAD0004ULL;
    if (!head || !maxp || !loca || !glyf) return 0xDEAD0005ULL;

    int16_t idx_fmt = be16s(head + 50);
    uint16_t num_glyphs = be16(maxp + 4);
    h = glorp_fnv1a64_u64(h, num_glyphs);

    for (uint16_t gid = 0; gid < num_glyphs; gid++) {
        uint32_t s = 0, e = 0;
        if (idx_fmt == 0) {
            if ((size_t)(gid + 1u) * 2u + 2u > loca_len) return 0xDEAD0006ULL;
            s = (uint32_t)be16(loca + (size_t)gid * 2u) * 2u;
            e = (uint32_t)be16(loca + (size_t)(gid + 1u) * 2u) * 2u;
        } else {
            if ((size_t)(gid + 1u) * 4u + 4u > loca_len) return 0xDEAD0007ULL;
            s = be32(loca + (size_t)gid * 4u);
            e = be32(loca + (size_t)(gid + 1u) * 4u);
        }
        if (e < s || e > glyf_len) return 0xDEAD0008ULL;
        if (e > s) {
            int16_t nc = be16s(glyf + s);
            int16_t xmin = be16s(glyf + s + 2);
            int16_t ymin = be16s(glyf + s + 4);
            int16_t xmax = be16s(glyf + s + 6);
            int16_t ymax = be16s(glyf + s + 8);
            h = glorp_fnv1a64_u64(h, (uint64_t)(int64_t)nc);
            h = glorp_fnv1a64_u64(h, (uint64_t)(int64_t)xmin);
            h = glorp_fnv1a64_u64(h, (uint64_t)(int64_t)ymin);
            h = glorp_fnv1a64_u64(h, (uint64_t)(int64_t)xmax);
            h = glorp_fnv1a64_u64(h, (uint64_t)(int64_t)ymax);
        }
    }
    return glorp_fnv1a64_bytes(h, sfnt, sfnt_len);
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t h = glorp_fnv1a64_init();

    /* Font 1: 24 glyphs, indexFormat=0 (short loca) */
    uint8_t *woff2_a = (uint8_t *)glorp_malloc(64u * 1024u);
    size_t woff2_a_len = 0;
    if (woff2_build_font_container(24, 0, 0xA11CEu, woff2_a, 64u * 1024u, &woff2_a_len) != 0) {
        return 0xBAD0001ULL;
    }
    uint8_t *sfnt_a = NULL;
    size_t sfnt_a_len = 0;
    if (woff2_to_sfnt(woff2_a, woff2_a_len, &sfnt_a, &sfnt_a_len) != 0) {
        return 0xBAD0002ULL;
    }
    h = glorp_fnv1a64_u64(h, woff2_a_len);
    h = glorp_fnv1a64_u64(h, sfnt_a_len);
    h = verify_reconstructed_sfnt(sfnt_a, sfnt_a_len, h);

    /* Font 2: 36 glyphs, indexFormat=1 (long loca) */
    uint8_t *woff2_b = (uint8_t *)glorp_malloc(96u * 1024u);
    size_t woff2_b_len = 0;
    if (woff2_build_font_container(36, 1, 0xB0B2026u, woff2_b, 96u * 1024u, &woff2_b_len) != 0) {
        return 0xBAD0003ULL;
    }
    uint8_t *sfnt_b = NULL;
    size_t sfnt_b_len = 0;
    if (woff2_to_sfnt(woff2_b, woff2_b_len, &sfnt_b, &sfnt_b_len) != 0) {
        return 0xBAD0004ULL;
    }
    h = glorp_fnv1a64_u64(h, woff2_b_len);
    h = glorp_fnv1a64_u64(h, sfnt_b_len);
    h = verify_reconstructed_sfnt(sfnt_b, sfnt_b_len, h);

    return h;
}
