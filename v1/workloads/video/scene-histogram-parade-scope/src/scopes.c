#include "scopes.h"
#include <string.h>

static inline uint8_t clamp_u8(int32_t v) {
    if (v < 0) return 0;
    if (v > 255) return 255;
    return (uint8_t)v;
}

void scopes_reset(ScopeState *st) {
    memset(st, 0, sizeof(*st));
}

void scopes_accumulate_rgb24(ScopeState *st, const uint8_t *rgb, int width, int height, int stride) {
    if (!st || !rgb || width <= 0 || height <= 0 || stride < width * 3) return;

    for (int y = 0; y < height; y++) {
        const uint8_t *row = rgb + (size_t)y * (size_t)stride;
        for (int x = 0; x < width; x++) {
            uint8_t r = row[x * 3 + 0];
            uint8_t g = row[x * 3 + 1];
            uint8_t b = row[x * 3 + 2];

            /* BT.709 studio-swing YCbCr (Y in [16..235], Cb/Cr in [16..240]) */
            int32_t luma = ((47 * (int32_t)r + 157 * (int32_t)g + 16 * (int32_t)b + 128) >> 8) + 16;
            int32_t cb   = ((-26 * (int32_t)r - 86 * (int32_t)g + 112 * (int32_t)b + 128) >> 8) + 128;
            int32_t cr   = ((112 * (int32_t)r - 102 * (int32_t)g - 10 * (int32_t)b + 128) >> 8) + 128;

            uint8_t yv = clamp_u8(luma);
            uint8_t ub = clamp_u8(cb);
            uint8_t vr = clamp_u8(cr);

            uint32_t col = (uint32_t)((x * SCOPE_COLS) / width);
            if (col >= SCOPE_COLS) col = SCOPE_COLS - 1;

            st->hist_r[r]++;
            st->hist_g[g]++;
            st->hist_b[b]++;
            st->hist_y[yv]++;

            if (st->parade_r[col][r] < UINT16_MAX) st->parade_r[col][r]++;
            if (st->parade_g[col][g] < UINT16_MAX) st->parade_g[col][g]++;
            if (st->parade_b[col][b] < UINT16_MAX) st->parade_b[col][b]++;
            if (st->waveform_y[col][yv] < UINT16_MAX) st->waveform_y[col][yv]++;

            st->vectorscope[(uint32_t)vr * 256u + (uint32_t)ub]++;
        }
    }
}

static uint8_t quantile_from_hist(const uint32_t hist[SCOPE_BINS], uint64_t target_rank) {
    uint64_t acc = 0;
    for (uint32_t i = 0; i < SCOPE_BINS; i++) {
        acc += hist[i];
        if (acc >= target_rank) return (uint8_t)i;
    }
    return 255;
}

void scopes_compute_metrics(const ScopeState *st, ScopeMetrics *out) {
    memset(out, 0, sizeof(*out));

    uint64_t total = 0;
    uint64_t sum_r = 0, sum_g = 0, sum_b = 0;
    for (uint32_t i = 0; i < SCOPE_BINS; i++) {
        total += st->hist_y[i];
        sum_r += (uint64_t)st->hist_r[i] * i;
        sum_g += (uint64_t)st->hist_g[i] * i;
        sum_b += (uint64_t)st->hist_b[i] * i;
        if (i <= 16) out->shadow_clipped += st->hist_y[i];
        if (i >= 235) out->highlight_clipped += st->hist_y[i];
    }
    out->total_pixels = (uint32_t)total;

    if (total > 0) {
        out->r_mean = (uint8_t)(sum_r / total);
        out->g_mean = (uint8_t)(sum_g / total);
        out->b_mean = (uint8_t)(sum_b / total);
        out->y_p01 = quantile_from_hist(st->hist_y, (total + 99u) / 100u);
        out->y_p50 = quantile_from_hist(st->hist_y, (total + 1u) / 2u);
        out->y_p99 = quantile_from_hist(st->hist_y, (total * 99u + 99u) / 100u);
    }

    for (uint32_t cr = 0; cr < 256; cr++) {
        int32_t dcr = (int32_t)cr - 128;
        for (uint32_t cb = 0; cb < 256; cb++) {
            uint32_t cnt = st->vectorscope[cr * 256u + cb];
            if (cnt == 0) continue;

            out->active_vec_cells++;
            int32_t dcb = (int32_t)cb - 128;
            uint32_t dist_sq = (uint32_t)(dcb * dcb + dcr * dcr);
            if (dist_sq > out->max_chroma_sq) out->max_chroma_sq = dist_sq;

            /* Skin-tone indicator corridor (I-line in CbCr space) */
            if (cb >= 102 && cb <= 125 && cr >= 134 && cr <= 160) {
                out->skin_tone_hits += cnt;
            }
        }
    }
}
