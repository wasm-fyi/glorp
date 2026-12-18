#include "tga.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <stdlib.h>

static void fill_ui_banner(uint8_t *rgba, uint16_t w, uint16_t h) {
    for (uint16_t y = 0; y < h; y++) {
        for (uint16_t x = 0; x < w; x++) {
            size_t i = ((size_t)y * (size_t)w + (size_t)x) * 4u;
            if (y < 12 || y >= h - 12 || x < 8 || x >= w - 8) {
                /* Long horizontal constant runs ideal for RLE */
                rgba[i + 0] = 28;
                rgba[i + 1] = 44;
                rgba[i + 2] = 78;
                rgba[i + 3] = 255;
            } else if ((x >= 16 && x < 48) && (y >= 20 && y < 44)) {
                /* Smooth horizontal gradient inside box */
                rgba[i + 0] = (uint8_t)(80 + (x - 16) * 5);
                rgba[i + 1] = (uint8_t)(160 + (y - 20) * 3);
                rgba[i + 2] = 210;
                rgba[i + 3] = (uint8_t)(128 + ((x + y) & 127));
            } else {
                rgba[i + 0] = 232;
                rgba[i + 1] = 236;
                rgba[i + 2] = 240;
                rgba[i + 3] = 255;
            }
        }
    }
}

static void fill_sprite_dither(uint8_t *rgba, uint16_t w, uint16_t h, uint32_t seed) {
    uint64_t rng = 0x9e3779b97f4a7c15ULL ^ (uint64_t)seed;
    for (uint16_t y = 0; y < h; y++) {
        for (uint16_t x = 0; x < w; x++) {
            size_t i = ((size_t)y * (size_t)w + (size_t)x) * 4u;
            if ((x & 3u) == 0u || (y & 3u) == 0u) {
                uint64_t r = glorp_splitmix64(&rng);
                rgba[i + 0] = (uint8_t)(r & 0xffu);
                rgba[i + 1] = (uint8_t)((r >> 8) & 0xffu);
                rgba[i + 2] = (uint8_t)((r >> 16) & 0xffu);
                rgba[i + 3] = (uint8_t)(192u + ((r >> 24) & 63u));
            } else {
                rgba[i + 0] = 24;
                rgba[i + 1] = 180;
                rgba[i + 2] = 140;
                rgba[i + 3] = 255;
            }
        }
    }
}

static uint64_t run_roundtrip(const uint8_t *rgba, uint16_t w, uint16_t h, uint8_t bpp, bool rle, bool top_origin) {
    static const uint8_t tag[8] = {'G', 'L', 'O', 'R', 'P', 'T', 'G', 'A'};
    size_t enc_sz = 0;
    uint8_t *enc = tga_encode(rgba, w, h, bpp, rle, top_origin, tag, 8u, &enc_sz);
    if (!enc) return 0;

    TgaHeader hdr;
    uint8_t *dec = tga_decode(enc, enc_sz, &hdr);
    if (!dec) {
        free(enc);
        return 0;
    }

    size_t npix = (size_t)w * (size_t)h;
    uint32_t mismatches = 0;
    for (size_t i = 0; i < npix; i++) {
        size_t p = i * 4u;
        if (dec[p + 0] != rgba[p + 0] || dec[p + 1] != rgba[p + 1] || dec[p + 2] != rgba[p + 2]) {
            mismatches++;
        }
        uint8_t exp_a = (bpp == 32u) ? rgba[p + 3] : 255u;
        if (dec[p + 3] != exp_a) mismatches++;
    }

    uint64_t h_enc = XXH64(enc, enc_sz, 0x76A0001ULL);
    uint64_t h_dec = XXH64(dec, npix * 4u, h_enc);
    h_dec ^= ((uint64_t)enc_sz << 20) ^ ((uint64_t)mismatches << 48) ^ (uint64_t)hdr.image_type;

    free(dec);
    free(enc);
    return h_dec;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t acc = glorp_fnv1a64_init();

    const uint16_t w1 = 64, h1 = 64;
    uint8_t *img1 = (uint8_t *)malloc((size_t)w1 * (size_t)h1 * 4u);
    fill_ui_banner(img1, w1, h1);

    const uint16_t w2 = 48, h2 = 48;
    uint8_t *img2 = (uint8_t *)malloc((size_t)w2 * (size_t)h2 * 4u);
    fill_sprite_dither(img2, w2, h2, 0x1234u);

    for (int rle = 0; rle <= 1; rle++) {
        for (int top = 0; top <= 1; top++) {
            acc = glorp_fnv1a64_u64(acc, run_roundtrip(img1, w1, h1, 32u, rle != 0, top != 0));
            acc = glorp_fnv1a64_u64(acc, run_roundtrip(img1, w1, h1, 24u, rle != 0, top != 0));
            acc = glorp_fnv1a64_u64(acc, run_roundtrip(img2, w2, h2, 32u, rle != 0, top != 0));
        }
    }

    free(img2);
    free(img1);
    return acc;
}
