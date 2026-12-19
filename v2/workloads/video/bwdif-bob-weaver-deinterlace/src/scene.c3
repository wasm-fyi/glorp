module scene;

import types;

// Deterministic fixed-point sine approximation in [-1024, +1024] for angle in [0, 256)
fn int sin_q10(int phase256) @inline {
    int p = phase256 & 255;
    int sign = 1;
    if (p >= 128) {
        p -= 128;
        sign = -1;
    }
    if (p > 64) {
        p = 128 - p;
    }
    // Parabolic approximation: 4*t*(1 - t) scaled to [0..1024]
    // Wait: t = p / 128 -> 4 * (p/64) * (1 - p/128) ...
    // Better: Bhaskara-style quadratic over [0..64]: (32*p - p*p/4)
    int q = (32 * p) - ((p * p) >> 2);
    return sign * q;
}

// Evaluates a rich 30i broadcast scene at exact temporal field timestamp `field_t`
// Contains:
//  - Static studio watermark / OSD bug (tests pure Weave recovery)
//  - Fast horizontal scrolling news ticker (tests temporal comb rejection)
//  - Rotating diagonal bar & concentric zone-plate (tests spatial edge-directed Bob)
//  - Color-bar chroma patches (tests 4:2:0 Cb/Cr field interpolation)
fn void render_progressive_moment(types::YuvFrame* dst, int field_t) {
    int scroll_x = field_t * 5;
    int diag_shift = field_t * 3;
    int wobble = sin_q10(field_t * 23);

    for (int y = 0; y < types::FRAME_H; y++) {
        for (int x = 0; x < types::FRAME_W; x++) {
            int luma = 38 + ((x * 5 + y * 3) >> 3);

            // 1. Concentric zone plate in upper-right quadrant
            int zx = x - 112;
            int zy = y - 44;
            int r2 = zx * zx + zy * zy;
            if (r2 < 1600) {
                int s = sin_q10((r2 >> 2) + field_t * 17);
                luma = 128 + ((s * 76) >> 10);
            }

            // 2. Rotating / translating high-contrast diagonal test bar
            int d = (x - 48) * 3 - (y - 52) * 2 + diag_shift;
            if (x >= 16 && x < 84 && y >= 24 && y < 86) {
                if (types::abs_i32(d) < 10) {
                    luma = 224;
                } else if (types::abs_i32(d) < 16) {
                    luma = 32;
                }
            }

            // 3. Static broadcast OSD bug at top-left (zero motion across all fields!)
            if (x >= 6 && x < 42 && y >= 6 && y < 20) {
                if (((x - 6) & 7) < 4 && ((y - 6) & 3) < 2) {
                    luma = 232;
                } else {
                    luma = 24;
                }
            }

            // 4. Scrolling bottom news ticker (fast horizontal motion)
            if (y >= 98 && y < 114) {
                int tx = (x + scroll_x) & 31;
                if (tx < 12 && y >= 101 && y < 111) {
                    luma = 228;
                } else {
                    luma = 48 + (wobble >> 5);
                }
            }

            dst.y[y * types::FRAME_W + x] = (char)types::clamp_u8(luma);
        }
    }

    // 4:2:0 Chroma planes
    for (int cy = 0; cy < types::CHROMA_H; cy++) {
        for (int cx = 0; cx < types::CHROMA_W; cx++) {
            int cb = 128 + (((cx + field_t * 2) * 3 - cy * 2) & 63) - 32;
            int cr = 128 + ((cy * 4 - (cx + field_t) * 2) & 63) - 32;

            // Static OSD color patch
            if (cx >= 3 && cx < 21 && cy >= 3 && cy < 10) {
                cb = 176;
                cr = 92;
            }
            // Moving chroma bar in ticker
            if (cy >= 49 && cy < 57) {
                int bx = ((cx + (scroll_x >> 1)) >> 3) & 3;
                if (bx == 0) { cb = 90; cr = 190; }
                else if (bx == 1) { cb = 185; cr = 85; }
                else if (bx == 2) { cb = 110; cr = 160; }
                else { cb = 128; cr = 128; }
            }

            dst.cb[cy * types::CHROMA_W + cx] = (char)types::clamp_u8(cb);
            dst.cr[cy * types::CHROMA_W + cx] = (char)types::clamp_u8(cr);
        }
    }
}

// Populates an interlaced field buffer: active field lines (y % 2 == parity) hold true
// progressive samples at `field_t`, while opposite-parity lines carry prior field residue
// (zeroed/stale until BWDIF reconstructs them).
fn void synthesize_interlaced_field(types::YuvFrame* dst, int field_t, int parity) {
    render_progressive_moment(dst, field_t);
    // Corrupt opposite-parity scanlines intentionally with stale pattern so BWDIF must never blindly copy them
    for (int y = 0; y < types::FRAME_H; y++) {
        if ((y & 1) != parity) {
            for (int x = 0; x < types::FRAME_W; x++) {
                dst.y[y * types::FRAME_W + x] = (char)((x * 13 + y * 7) & 255);
            }
        }
    }
    for (int cy = 0; cy < types::CHROMA_H; cy++) {
        if ((cy & 1) != parity) {
            for (int cx = 0; cx < types::CHROMA_W; cx++) {
                dst.cb[cy * types::CHROMA_W + cx] = (char)128;
                dst.cr[cy * types::CHROMA_W + cx] = (char)128;
            }
        }
    }
}
