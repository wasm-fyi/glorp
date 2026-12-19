#include "graphite.hpp"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>
#include "xxhash.h"

namespace graphite {

void DeferredRenderer::init() {
    op_count = 0;
    memset(tile_counts, 0, sizeof(tile_counts));
    atlas.init();
}

void DeferredRenderer::submit_path(const VectorPath &path, const Affine2D &ctm,
                                   DrawKind kind, const PaintStyle &paint) {
    if (op_count >= MAX_DRAW_OPS) return;

    FlatPath fp;
    flatten_path(path, ctm, fp);
    if (fp.count == 0) return;

    int pad = 1;
    if (kind == DrawKind::SdfStroke) {
        pad = (int)ceilf(paint.stroke_half_width + paint.sdf_aa_width) + 2;
    } else if (kind == DrawKind::SdfDropShadow) {
        pad = (int)ceilf(paint.stroke_half_width + paint.sdf_aa_width * 2.0f) + 2;
    }

    int x0 = (int)floorf(fp.min_x) - pad;
    int y0 = (int)floorf(fp.min_y) - pad;
    int x1 = (int)ceilf(fp.max_x) + pad;
    int y1 = (int)ceilf(fp.max_y) + pad;

    int w = x1 - x0;
    int h = y1 - y0;
    if (w <= 0 || h <= 0) return;

    // Reject completely off-canvas geometry
    if (x1 <= 0 || y1 <= 0 || x0 >= CANVAS_W || y0 >= CANVAS_H) return;

    int atlas_slot = -1;
    if (kind == DrawKind::FillMask) {
        atlas_slot = atlas.acquire_mask(path, ctm, fp, x0, y0, w, h);
    } else {
        atlas_slot = atlas.acquire_sdf(path, ctm, fp, x0, y0, w, h, paint.dash_period);
    }
    if (atlas_slot < 0) return;

    uint16_t oid = op_count++;
    ops[oid] = {kind, paint, {x0, y0, x1, y1}, (uint16_t)atlas_slot, (int16_t)pad};

    // Deferred tile binning: register DrawOp only in tiles overlapping its bounding rect
    int tx0 = x0 < 0 ? 0 : (x0 / TILE_SIZE);
    int ty0 = y0 < 0 ? 0 : (y0 / TILE_SIZE);
    int tx1 = (x1 - 1) >= CANVAS_W ? (TILES_X - 1) : ((x1 - 1) / TILE_SIZE);
    int ty1 = (y1 - 1) >= CANVAS_H ? (TILES_Y - 1) : ((y1 - 1) / TILE_SIZE);

    for (int ty = ty0; ty <= ty1; ++ty) {
        for (int tx = tx0; tx <= tx1; ++tx) {
            int tid = ty * TILES_X + tx;
            if (tile_counts[tid] < 48) {
                tile_bins[tid][tile_counts[tid]++] = oid;
            }
        }
    }
}

/// Evaluates paint color `(r, g, b, a)` for 4 horizontally adjacent pixels using
/// Wasm 3.0 `relaxed-simd` linear/radial gradient interpolation.
static inline void eval_paint_4_simd(const PaintStyle &p, int wx, int wy,
                                     uint8_t out_rgba[16]) {
    if (p.kind == PaintKind::Solid) {
        for (int k = 0; k < 4; ++k) {
            out_rgba[k * 4 + 0] = p.c0.r;
            out_rgba[k * 4 + 1] = p.c0.g;
            out_rgba[k * 4 + 2] = p.c0.b;
            out_rgba[k * 4 + 3] = p.c0.a;
        }
        return;
    }

    const v128_t v_zero = wasm_f32x4_splat(0.0f);
    const v128_t v_one = wasm_f32x4_splat(1.0f);
    v128_t v_x = wasm_f32x4_add(wasm_f32x4_splat((float)wx),
                                wasm_f32x4_make(0.5f, 1.5f, 2.5f, 3.5f));
    v128_t v_y = wasm_f32x4_splat((float)wy + 0.5f);
    v128_t t;

    if (p.kind == PaintKind::LinearGrad) {
        float dx = p.p1x - p.p0x;
        float dy = p.p1y - p.p0y;
        float inv_l2 = 1.0f / (dx * dx + dy * dy + 1e-6f);
        v128_t rx = wasm_f32x4_sub(v_x, wasm_f32x4_splat(p.p0x));
        v128_t ry = wasm_f32x4_sub(v_y, wasm_f32x4_splat(p.p0y));
        v128_t proj = wasm_f32x4_relaxed_madd(
            rx, wasm_f32x4_splat(dx), wasm_f32x4_mul(ry, wasm_f32x4_splat(dy)));
        t = wasm_f32x4_mul(proj, wasm_f32x4_splat(inv_l2));
    } else {
        // Radial gradient centered at (p0x, p0y) with radius p1x
        v128_t rx = wasm_f32x4_sub(v_x, wasm_f32x4_splat(p.p0x));
        v128_t ry = wasm_f32x4_sub(v_y, wasm_f32x4_splat(p.p0y));
        v128_t r2 = wasm_f32x4_relaxed_madd(rx, rx, wasm_f32x4_mul(ry, ry));
        float inv_r = 1.0f / (p.p1x > 1.0f ? p.p1x : 1.0f);
        t = wasm_f32x4_mul(wasm_f32x4_sqrt(r2), wasm_f32x4_splat(inv_r));
    }

    t = wasm_f32x4_relaxed_min(wasm_f32x4_relaxed_max(t, v_zero), v_one);

    // Lerp 4 channels using relaxed FMA: c0 + (c1 - c0) * t
    auto lerp_chan = [&](uint8_t c0, uint8_t c1, int32_t out[4]) {
        v128_t v0 = wasm_f32x4_splat((float)c0);
        v128_t vd = wasm_f32x4_splat((float)c1 - (float)c0);
        v128_t vf = wasm_f32x4_relaxed_madd(vd, t, wasm_f32x4_add(v0, wasm_f32x4_splat(0.5f)));
        v128_t vi = wasm_i32x4_relaxed_trunc_f32x4(vf);
        wasm_v128_store(out, vi);
    };

    int32_t cr[4], cg[4], cb[4], ca[4];
    lerp_chan(p.c0.r, p.c1.r, cr);
    lerp_chan(p.c0.g, p.c1.g, cg);
    lerp_chan(p.c0.b, p.c1.b, cb);
    lerp_chan(p.c0.a, p.c1.a, ca);

    for (int k = 0; k < 4; ++k) {
        out_rgba[k * 4 + 0] = (uint8_t)cr[k];
        out_rgba[k * 4 + 1] = (uint8_t)cg[k];
        out_rgba[k * 4 + 2] = (uint8_t)cb[k];
        out_rgba[k * 4 + 3] = (uint8_t)ca[k];
    }
}

/// Converts 4 Q8.8 SDF samples into anti-aliased 8-bit coverage values using
/// Wasm 3.0 `relaxed-simd` analytic stroke / drop-shadow smoothstep.
static inline void sdf_to_coverage_4_simd(const int16_t sdf_q88[4],
                                          DrawKind kind,
                                          float half_width,
                                          float aa_width,
                                          uint8_t out_cov[4]) {
    v128_t v_raw = wasm_f32x4_make((float)sdf_q88[0], (float)sdf_q88[1],
                                   (float)sdf_q88[2], (float)sdf_q88[3]);
    v128_t dist = wasm_f32x4_mul(v_raw, wasm_f32x4_splat(1.0f / 256.0f));

    // Signed stroke distance: d_signed = dist - half_width
    v128_t d_signed = wasm_f32x4_sub(dist, wasm_f32x4_splat(half_width));
    float inv_aa = 1.0f / (aa_width > 0.25f ? aa_width : 0.25f);

    // Smooth linear ramp: cov = clamp(0.5 - d_signed * inv_aa, 0, 1)
    v128_t cov = wasm_f32x4_relaxed_nmadd(d_signed, wasm_f32x4_splat(inv_aa),
                                          wasm_f32x4_splat(0.5f));
    cov = wasm_f32x4_relaxed_min(wasm_f32x4_relaxed_max(cov, wasm_f32x4_splat(0.0f)),
                                 wasm_f32x4_splat(1.0f));

    if (kind == DrawKind::SdfDropShadow) {
        // Cubic Hermite smoothstep: cov * cov * (3 - 2 * cov)
        v128_t s = wasm_f32x4_relaxed_nmadd(cov, wasm_f32x4_splat(2.0f), wasm_f32x4_splat(3.0f));
        cov = wasm_f32x4_mul(wasm_f32x4_mul(cov, cov), s);
    }

    v128_t c255 = wasm_i32x4_relaxed_trunc_f32x4(
        wasm_f32x4_relaxed_madd(cov, wasm_f32x4_splat(255.0f), wasm_f32x4_splat(0.5f)));
    int32_t cl[4];
    wasm_v128_store(cl, c255);
    out_cov[0] = (uint8_t)cl[0];
    out_cov[1] = (uint8_t)cl[1];
    out_cov[2] = (uint8_t)cl[2];
    out_cov[3] = (uint8_t)cl[3];
}

/// Composites a single pixel `(sr, sg, sb, sa)` with mask coverage `cov` onto `dst`
/// supporting SrcOver, Screen, and Multiply blend modes.
static inline void blend_pixel(uint8_t *dst, uint8_t sr, uint8_t sg, uint8_t sb,
                               uint8_t sa, uint8_t cov, BlendMode mode) {
    uint32_t eff_a = ((uint32_t)sa * (uint32_t)cov + 127u) / 255u;
    if (eff_a == 0) return;

    uint32_t dr = dst[0], dg = dst[1], db = dst[2], da = dst[3];
    uint32_t br = sr, bg = sg, bb = sb;

    if (mode == BlendMode::Screen) {
        br = 255u - (((255u - sr) * (255u - dr) + 127u) / 255u);
        bg = 255u - (((255u - sg) * (255u - dg) + 127u) / 255u);
        bb = 255u - (((255u - sb) * (255u - db) + 127u) / 255u);
    } else if (mode == BlendMode::Multiply) {
        br = (sr * dr + 127u) / 255u;
        bg = (sg * dg + 127u) / 255u;
        bb = (sb * db + 127u) / 255u;
    }

    uint32_t inv_a = 255u - eff_a;
    dst[0] = (uint8_t)((br * eff_a + dr * inv_a + 127u) / 255u);
    dst[1] = (uint8_t)((bg * eff_a + dg * inv_a + 127u) / 255u);
    dst[2] = (uint8_t)((bb * eff_a + db * inv_a + 127u) / 255u);
    dst[3] = (uint8_t)(eff_a + ((da * inv_a + 127u) / 255u));
}

/// Wasm 3.0 `relaxed-simd` 4-pixel RGBA8 channel swizzle & tone-finish pass on a completed tile
/// using `wasm_i8x16_relaxed_swizzle` and `wasm_i32x4_relaxed_laneselect`.
static void finalize_tile_pixels_simd(uint8_t *tile_rgba, uint32_t pixel_count) {
    // Identity + subtle premul-clamp pass via relaxed swizzle (indices 0..15 deterministic)
    const v128_t swiz_id = wasm_i8x16_make(0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15);
    const v128_t alpha_mask = wasm_i32x4_splat((int32_t)0xFF000000u);
    const v128_t opaque_a = wasm_i32x4_splat((int32_t)0xFF000000u);

    for (uint32_t i = 0; i < pixel_count; i += 4) {
        v128_t px = wasm_v128_load(tile_rgba + i * 4);
        v128_t sw = wasm_i8x16_relaxed_swizzle(px, swiz_id);
        v128_t out = wasm_i32x4_relaxed_laneselect(opaque_a, sw, alpha_mask);
        wasm_v128_store(tile_rgba + i * 4, out);
    }
}

/// Executes all 64 deferred 32x32 tiles, pulling cached R8 masks from Memory 1 ($atlas_mask)
/// and Q8.8 SDF slices from Memory 2 ($atlas_sdf), shading with relaxed-SIMD, committing
/// each tile into Memory 2's framebuffer slab, and hashing the full composited image via XXH64.
uint64_t DeferredRenderer::render_all_tiles(uint32_t frame_id) {
    uint8_t tile_fb[TILE_SIZE * TILE_SIZE * 4];
    uint8_t mask_row[TILE_SIZE];
    int16_t sdf_row[TILE_SIZE];
    uint8_t cov_row[TILE_SIZE];

    uint64_t bin_digest = glorp_fnv1a64_init();

    for (int ty = 0; ty < TILES_Y; ++ty) {
        for (int tx = 0; tx < TILES_X; ++tx) {
            const int tile_x0 = tx * TILE_SIZE;
            const int tile_y0 = ty * TILE_SIZE;
            const int tid = ty * TILES_X + tx;
            const uint16_t n_ops = tile_counts[tid];

            bin_digest = glorp_fnv1a64_u64(bin_digest, ((uint64_t)tid << 16) | n_ops);

            // Clear tile to subtle vertical dark-slate UI backdrop gradient
            for (int row = 0; row < TILE_SIZE; ++row) {
                uint8_t bg_r = (uint8_t)(16 + ((tile_y0 + row) >> 4));
                uint8_t bg_g = (uint8_t)(20 + ((tile_y0 + row) >> 3));
                uint8_t bg_b = (uint8_t)(30 + ((tile_y0 + row) >> 2));
                uint8_t *dst = tile_fb + row * TILE_SIZE * 4;
                for (int col = 0; col < TILE_SIZE; ++col) {
                    dst[col * 4 + 0] = bg_r;
                    dst[col * 4 + 1] = bg_g;
                    dst[col * 4 + 2] = bg_b;
                    dst[col * 4 + 3] = 255;
                }
            }

            // Replay binned DrawOps in painter's order for this 32x32 tile
            for (uint16_t bi = 0; bi < n_ops; ++bi) {
                const DrawOp &op = ops[tile_bins[tid][bi]];
                const AtlasEntry &ae = atlas.entries[op.atlas_idx];
                if (!ae.occupied) continue;

                int x0 = op.screen_bounds.x0 > tile_x0 ? op.screen_bounds.x0 : tile_x0;
                int y0 = op.screen_bounds.y0 > tile_y0 ? op.screen_bounds.y0 : tile_y0;
                int x1 = op.screen_bounds.x1 < (tile_x0 + TILE_SIZE) ? op.screen_bounds.x1 : (tile_x0 + TILE_SIZE);
                int y1 = op.screen_bounds.y1 < (tile_y0 + TILE_SIZE) ? op.screen_bounds.y1 : (tile_y0 + TILE_SIZE);
                int span_w = x1 - x0;
                if (span_w <= 0 || y1 <= y0) continue;

                for (int wy = y0; wy < y1; ++wy) {
                    int local_y = wy - op.screen_bounds.y0;
                    int local_x = x0 - op.screen_bounds.x0;
                    if (local_y < 0 || local_y >= ae.height || local_x < 0 || local_x + span_w > ae.width) {
                        continue;
                    }

                    if (op.draw_kind == DrawKind::FillMask) {
                        mask_atlas_fetch_row(ae.atlas_x + local_x, ae.atlas_y + local_y,
                                             cov_row, span_w);
                    } else {
                        sdf_atlas_fetch_row(ae.atlas_x + local_x, ae.atlas_y + local_y,
                                            sdf_row, span_w);
                        int k = 0;
                        for (; k + 4 <= span_w; k += 4) {
                            sdf_to_coverage_4_simd(sdf_row + k, op.draw_kind,
                                                   op.paint.stroke_half_width,
                                                   op.paint.sdf_aa_width, cov_row + k);
                        }
                        for (; k < span_w; ++k) {
                            int16_t tmp4[4] = {sdf_row[k], 32767, 32767, 32767};
                            uint8_t out4[4];
                            sdf_to_coverage_4_simd(tmp4, op.draw_kind,
                                                   op.paint.stroke_half_width,
                                                   op.paint.sdf_aa_width, out4);
                            cov_row[k] = out4[0];
                        }
                    }

                    uint8_t *dst_row = tile_fb + ((wy - tile_y0) * TILE_SIZE + (x0 - tile_x0)) * 4;
                    uint8_t paint4[16];
                    int px = 0;
                    for (; px + 4 <= span_w; px += 4) {
                        eval_paint_4_simd(op.paint, x0 + px, wy, paint4);
                        for (int k = 0; k < 4; ++k) {
                            blend_pixel(dst_row + (px + k) * 4,
                                        paint4[k * 4 + 0], paint4[k * 4 + 1],
                                        paint4[k * 4 + 2], paint4[k * 4 + 3],
                                        cov_row[px + k], op.paint.blend);
                        }
                    }
                    if (px < span_w) {
                        eval_paint_4_simd(op.paint, x0 + px, wy, paint4);
                        for (int k = 0; px + k < span_w; ++k) {
                            blend_pixel(dst_row + (px + k) * 4,
                                        paint4[k * 4 + 0], paint4[k * 4 + 1],
                                        paint4[k * 4 + 2], paint4[k * 4 + 3],
                                        cov_row[px + k], op.paint.blend);
                        }
                    }
                }
            }

            finalize_tile_pixels_simd(tile_fb, TILE_SIZE * TILE_SIZE);
            // Commit completed 32x32 RGBA8 tile into Wasm 3.0 Memory 2 framebuffer slab
            fb_commit_tile(tile_x0, tile_y0, tile_fb, TILE_SIZE, TILE_SIZE);
            (void)mask_row;
        }
    }

    // Read back composited framebuffer rows from Memory 2 and hash with real XXH64
    uint8_t scanline[CANVAS_W * 4];
    uint64_t fb_hash = 0x9e3779b97f4a7c15ULL ^ (uint64_t)frame_id;
    for (int y = 0; y < CANVAS_H; ++y) {
        fb_read_row(y, scanline);
        fb_hash = XXH64(scanline, sizeof(scanline), fb_hash);
    }

    return glorp_fnv1a64_u64(bin_digest, fb_hash);
}

} // namespace graphite
