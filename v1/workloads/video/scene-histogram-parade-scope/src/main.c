#include "glorp_shim.h"
#include "scopes.h"
#include "xxhash.h"
#include <string.h>

#define FRAME_W 128
#define FRAME_H 96

static void fill_smpte_bars(uint8_t *rgb, int w, int h) {
    static const uint8_t bars[7][3] = {
        {191, 191, 191}, /* 75% White */
        {191, 191, 0},   /* Yellow */
        {0,   191, 191}, /* Cyan */
        {0,   191, 0},   /* Green */
        {191, 0,   191}, /* Magenta */
        {191, 0,   0},   /* Red */
        {0,   0,   191}, /* Blue */
    };
    for (int y = 0; y < h; y++) {
        uint8_t *row = rgb + (size_t)y * (size_t)w * 3u;
        for (int x = 0; x < w; x++) {
            int idx = (x * 7) / w;
            if (idx > 6) idx = 6;
            row[x * 3 + 0] = bars[idx][0];
            row[x * 3 + 1] = bars[idx][1];
            row[x * 3 + 2] = bars[idx][2];
        }
    }
}

static void fill_graded_scene(uint8_t *rgb, int w, int h, int scene) {
    for (int y = 0; y < h; y++) {
        uint8_t *row = rgb + (size_t)y * (size_t)w * 3u;
        for (int x = 0; x < w; x++) {
            int32_t r = 0, g = 0, b = 0;
            if (scene == 0) {
                /* Warm skin-tone subject + teal shadow vignette */
                int32_t dx = x - (w / 2);
                int32_t dy = y - (h / 2);
                if (dx * dx + dy * dy < 900) {
                    r = 204 - (y & 7);
                    g = 152 - ((x + y) & 7);
                    b = 122 - (x & 7);
                } else {
                    r = 24 + (x >> 2);
                    g = 48 + (y >> 2);
                    b = 76 + ((x + y) >> 3);
                }
            } else if (scene == 1) {
                /* High-contrast sunset with specular highlight clipping */
                r = 40 + (x * 225) / w;
                g = 20 + (y * 165) / h;
                b = 90 - (y * 70) / h;
                if (y < 14 && x > w - 28) { r = 255; g = 252; b = 246; }
            } else if (scene == 2) {
                /* Log-C low-contrast flat profile */
                r = 92 + ((x * 64) / w);
                g = 96 + ((y * 58) / h);
                b = 94 + (((x ^ y) & 31));
            } else {
                /* Cool neon cyber street */
                r = ((x * 3 + scene * 19) & 127) + 20;
                g = 40 + ((y * 140) / h);
                b = 110 + ((x * 130) / w);
            }
            row[x * 3 + 0] = (uint8_t)(r < 0 ? 0 : (r > 255 ? 255 : r));
            row[x * 3 + 1] = (uint8_t)(g < 0 ? 0 : (g > 255 ? 255 : g));
            row[x * 3 + 2] = (uint8_t)(b < 0 ? 0 : (b > 255 ? 255 : b));
        }
    }
}

static uint64_t verify_kat(ScopeState *st, uint8_t *frame) {
    ScopeMetrics m;

    /* 1. Neutral 50% gray frame: zero chroma spread, single vectorscope cell at (128,128) */
    memset(frame, 128, (size_t)FRAME_W * FRAME_H * 3u);
    scopes_reset(st);
    scopes_accumulate_rgb24(st, frame, FRAME_W, FRAME_H, FRAME_W * 3);
    scopes_compute_metrics(st, &m);
    if (m.total_pixels != FRAME_W * FRAME_H) return 0xDEAD0001;
    if (st->hist_r[128] != FRAME_W * FRAME_H) return 0xDEAD0002;
    if (m.active_vec_cells != 1 || st->vectorscope[128u * 256u + 128u] != FRAME_W * FRAME_H) {
        return 0xDEAD0003;
    }
    if (m.max_chroma_sq != 0 || m.skin_tone_hits != 0) return 0xDEAD0004;

    /* 2. SMPTE 75% color bars: exactly 7 discrete vectorscope clusters */
    fill_smpte_bars(frame, FRAME_W, FRAME_H);
    scopes_reset(st);
    scopes_accumulate_rgb24(st, frame, FRAME_W, FRAME_H, FRAME_W * 3);
    scopes_compute_metrics(st, &m);
    if (m.active_vec_cells != 7) return 0xDEAD0005;
    if (m.shadow_clipped != 0 || m.highlight_clipped != 0) return 0xDEAD0006;

    return XXH64(&m, sizeof(m), 0x5C09E64ULL);
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    ScopeState *st = (ScopeState *)glorp_malloc(sizeof(ScopeState));
    uint8_t *frame = (uint8_t *)glorp_malloc((size_t)FRAME_W * FRAME_H * 3u);
    if (!st || !frame) return 0xDEAD0010;

    uint64_t h = verify_kat(st, frame);
    if ((h >> 32) == 0 && (h & 0xFFFF0000ULL) == 0xDEAD0000ULL) return h;

    ScopeMetrics metrics;
    for (int scene = 0; scene < 6; scene++) {
        if (scene == 4) {
            fill_smpte_bars(frame, FRAME_W, FRAME_H);
        } else {
            fill_graded_scene(frame, FRAME_W, FRAME_H, scene % 4);
        }

        scopes_reset(st);
        scopes_accumulate_rgb24(st, frame, FRAME_W, FRAME_H, FRAME_W * 3);
        scopes_compute_metrics(st, &metrics);

        h = XXH64(&metrics, sizeof(metrics), h);
        h = XXH64(st->hist_y, sizeof(st->hist_y), h);
        h = XXH64(st->parade_r, sizeof(st->parade_r), h);
        h = XXH64(st->waveform_y, sizeof(st->waveform_y), h);
        h = XXH64(st->vectorscope, sizeof(st->vectorscope), h);
    }

    return h;
}
