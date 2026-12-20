#ifndef SCOPES_H
#define SCOPES_H

#include <stddef.h>
#include <stdint.h>

#define SCOPE_BINS 256
#define SCOPE_COLS 64
#define VEC_GRID_SIZE (256u * 256u)

typedef struct ScopeMetrics {
    uint32_t total_pixels;
    uint32_t shadow_clipped;    /* Y <= 16 */
    uint32_t highlight_clipped; /* Y >= 235 */
    uint32_t active_vec_cells;  /* non-zero cells in 256x256 CbCr grid */
    uint32_t skin_tone_hits;    /* pixels inside I-line skin corridor */
    uint32_t max_chroma_sq;     /* max (Cb-128)^2 + (Cr-128)^2 */
    uint8_t y_p01;
    uint8_t y_p50;
    uint8_t y_p99;
    uint8_t r_mean;
    uint8_t g_mean;
    uint8_t b_mean;
} ScopeMetrics;

typedef struct ScopeState {
    uint32_t hist_r[SCOPE_BINS];
    uint32_t hist_g[SCOPE_BINS];
    uint32_t hist_b[SCOPE_BINS];
    uint32_t hist_y[SCOPE_BINS];
    uint16_t parade_r[SCOPE_COLS][SCOPE_BINS];
    uint16_t parade_g[SCOPE_COLS][SCOPE_BINS];
    uint16_t parade_b[SCOPE_COLS][SCOPE_BINS];
    uint16_t waveform_y[SCOPE_COLS][SCOPE_BINS];
    uint32_t vectorscope[VEC_GRID_SIZE];
} ScopeState;

void scopes_reset(ScopeState *st);
void scopes_accumulate_rgb24(ScopeState *st, const uint8_t *rgb, int width, int height, int stride);
void scopes_compute_metrics(const ScopeState *st, ScopeMetrics *out);

#endif /* SCOPES_H */
