#include "span_compositor.hpp"
#include "glorp_shim.h"
#include <wasm_simd128.h>
#include <math.h>
#include <string.h>

namespace ass {

void init_video_frame(VideoFrame* vf, int32_t w, int32_t h, int32_t time_cs) {
    vf->width = w;
    vf->height = h;
    vf->rgba = (uint8_t*)glorp_malloc((size_t)(w * h * 4));
    float t = (float)time_cs * 0.01f;

    for (int32_t y = 0; y < h; y++) {
        uint8_t* row = vf->rgba + y * w * 4;
        float fy = (float)y / (float)h;
        for (int32_t x = 0; x < w; x++) {
            float fx = (float)x / (float)w;
            // Synthetic BT.601-inspired cinema backdrop (sky/city/checker motion)
            float wave = sinf(fx * 6.0f + t * 1.4f) * cosf(fy * 4.5f - t * 0.8f);
            int32_t r = (int32_t)(28.0f + 72.0f * fx + 26.0f * wave);
            int32_t g = (int32_t)(36.0f + 88.0f * (1.0f - fy) + 22.0f * wave);
            int32_t b = (int32_t)(64.0f + 110.0f * (0.5f + 0.5f * fy) - 18.0f * wave);
            if (((x >> 4) + (y >> 4) + (time_cs / 25)) & 1) {
                r += 10; g += 10; b += 14;
            }
            row[x * 4 + 0] = (uint8_t)(r < 0 ? 0 : (r > 255 ? 255 : r));
            row[x * 4 + 1] = (uint8_t)(g < 0 ? 0 : (g > 255 ? 255 : g));
            row[x * 4 + 2] = (uint8_t)(b < 0 ? 0 : (b > 255 ? 255 : b));
            row[x * 4 + 3] = 255;
        }
    }
}

void composite_rle_solid_simd(VideoFrame* vf, const RleImage& rle, Color col,
                              int32_t clip_x0, int32_t clip_x1) {
    if (col.a == 0 || clip_x0 >= clip_x1) return;
    if (clip_x0 < 0) clip_x0 = 0;
    if (clip_x1 > vf->width) clip_x1 = vf->width;

    // Broadcast [R, G, B, 255] in 16-bit lanes for 2 pixels at a time (8 lanes)
    const v128_t src16 = wasm_i16x8_make(
        (int16_t)col.r, (int16_t)col.g, (int16_t)col.b, 255,
        (int16_t)col.r, (int16_t)col.g, (int16_t)col.b, 255);
    const v128_t c128 = wasm_i16x8_splat(128);
    const v128_t c255 = wasm_i16x8_splat(255);

    for (int32_t y = 0; y < rle.height && y < vf->height; y++) {
        const RleRow& rr = rle.rows[y];
        if (rr.count == 0) continue;
        uint8_t* dst_row = vf->rgba + y * vf->width * 4;

        for (int32_t i = 0; i < rr.count; i++) {
            const RleSpan& sp = rle.spans[rr.offset + i];
            int32_t x0 = sp.x0 > clip_x0 ? sp.x0 : clip_x0;
            int32_t x1 = sp.x1 < clip_x1 ? sp.x1 : clip_x1;
            if (x0 >= x1) continue;

            uint16_t eff_a = (uint16_t)(((uint32_t)sp.cov * (uint32_t)col.a + 127u) / 255u);
            if (eff_a == 0) continue;

            if (eff_a == 255) {
                uint32_t packed = (uint32_t)col.r | ((uint32_t)col.g << 8) |
                                  ((uint32_t)col.b << 16) | (255u << 24);
                v128_t vfill = wasm_i32x4_splat((int32_t)packed);
                int32_t x = x0;
                for (; x + 4 <= x1; x += 4) {
                    wasm_v128_store(dst_row + x * 4, vfill);
                }
                for (; x < x1; x++) {
                    dst_row[x * 4 + 0] = col.r;
                    dst_row[x * 4 + 1] = col.g;
                    dst_row[x * 4 + 2] = col.b;
                    dst_row[x * 4 + 3] = 255;
                }
                continue;
            }

            v128_t a_vec = wasm_i16x8_splat((int16_t)eff_a);
            v128_t inv_a_vec = wasm_i16x8_sub(c255, a_vec);
            int32_t x = x0;
            for (; x + 2 <= x1; x += 2) {
                v128_t dst8 = wasm_v128_load64_zero(dst_row + x * 4);
                v128_t dst16 = wasm_u16x8_extend_low_u8x16(dst8);
                v128_t num = wasm_i16x8_add(
                    wasm_i16x8_mul(src16, a_vec),
                    wasm_i16x8_mul(dst16, inv_a_vec));
                // Divide by 255 approximately: (num + 128 + (num >> 8)) >> 8
                v128_t sum = wasm_i16x8_add(num, wasm_i16x8_add(c128, wasm_u16x8_shr(num, 8)));
                v128_t res16 = wasm_u16x8_shr(sum, 8);
                v128_t packed = wasm_u8x16_narrow_i16x8(res16, res16);
                wasm_v128_store64_lane(dst_row + x * 4, packed, 0);
            }
            uint16_t inv_a = (uint16_t)(255u - eff_a);
            for (; x < x1; x++) {
                uint8_t* p = dst_row + x * 4;
                p[0] = (uint8_t)(((uint32_t)col.r * eff_a + (uint32_t)p[0] * inv_a + 127u) / 255u);
                p[1] = (uint8_t)(((uint32_t)col.g * eff_a + (uint32_t)p[1] * inv_a + 127u) / 255u);
                p[2] = (uint8_t)(((uint32_t)col.b * eff_a + (uint32_t)p[2] * inv_a + 127u) / 255u);
                p[3] = 255;
            }
        }
    }
}

static void build_rect_clip_rle(int32_t w, int32_t h, float x0, float y0, float x1, float y1, RleImage* out) {
    out->clear();
    int32_t ix0 = (int32_t)floorf(x0 + 0.5f);
    int32_t iy0 = (int32_t)floorf(y0 + 0.5f);
    int32_t ix1 = (int32_t)floorf(x1 + 0.5f);
    int32_t iy1 = (int32_t)floorf(y1 + 0.5f);
    if (ix0 < 0) ix0 = 0;
    if (iy0 < 0) iy0 = 0;
    if (ix1 > w) ix1 = w;
    if (iy1 > h) iy1 = h;
    for (int32_t y = iy0; y < iy1; y++) {
        out->push_span(y, (int16_t)ix0, (int16_t)ix1, 255);
    }
}

uint64_t render_ass_frame(VideoFrame* vf, const Script& script, int32_t time_cs) {
    uint64_t span_stats = 0;

    RleImage fill_rle, stroke_rle, shad_rle, clip_rle, masked_rle;
    fill_rle.init(vf->width, vf->height);
    stroke_rle.init(vf->width, vf->height);
    shad_rle.init(vf->width, vf->height);
    clip_rle.init(vf->width, vf->height);
    masked_rle.init(vf->width, vf->height);

    Path run_paths[24];
    float run_x0[24], run_x1[24];

    for (int32_t ei = 0; ei < script.event_count; ei++) {
        const DialogueEvent& ev = script.events[ei];
        if (time_cs < ev.start_cs || time_cs >= ev.end_cs) continue;
        if (ev.run_count == 0) continue;

        const Style* st = find_style(&script, ev.style_name);
        float font_size = st ? st->font_size : 22.0f;

        // Compute total horizontal width for alignment
        float total_w = 0.0f;
        for (int32_t ri = 0; ri < ev.run_count; ri++) {
            const SyllableRun& r = ev.runs[ri];
            if (r.draw_mode > 0) continue;
            float w = font_size * 0.56f * r.scale_x;
            for (int32_t k = 0; k < r.text_len; k++) {
                total_w += (r.text[k] == ' ') ? (w * 0.6f) : w;
            }
        }

        // Determine anchor position
        float anchor_x = (float)vf->width * 0.5f;
        float anchor_y = (float)vf->height - (st ? (float)st->margin_v : 14.0f);
        if (ev.has_move) {
            float u = 0.0f;
            if (ev.move_t2_cs > ev.move_t1_cs) {
                u = (float)(time_cs - ev.move_t1_cs) / (float)(ev.move_t2_cs - ev.move_t1_cs);
                if (u < 0.0f) u = 0.0f;
                if (u > 1.0f) u = 1.0f;
            }
            anchor_x = ev.move_x1 + (ev.move_x2 - ev.move_x1) * u;
            anchor_y = ev.move_y1 + (ev.move_y2 - ev.move_y1) * u;
        } else if (ev.has_pos) {
            anchor_x = ev.pos_x;
            anchor_y = ev.pos_y;
        } else {
            int32_t h_align = (ev.alignment - 1) % 3; // 0=left, 1=center, 2=right
            int32_t v_align = (ev.alignment - 1) / 3; // 0=bottom, 1=mid, 2=top
            if (h_align == 0) anchor_x = st ? (float)st->margin_l : 16.0f;
            else if (h_align == 2) anchor_x = (float)vf->width - (st ? (float)st->margin_r : 16.0f);
            if (v_align == 1) anchor_y = (float)vf->height * 0.5f;
            else if (v_align == 2) anchor_y = (st ? (float)st->margin_v : 14.0f) + font_size;
        }

        int32_t h_align = (ev.alignment - 1) % 3;
        float pen_x = anchor_x;
        if (h_align == 1) pen_x -= total_w * 0.5f;
        else if (h_align == 2) pen_x -= total_w;

        // Build clip mask RLE if active
        if (ev.clip.active) {
            if (ev.clip.is_rect) {
                build_rect_clip_rle(vf->width, vf->height, ev.clip.rx0, ev.clip.ry0, ev.clip.rx1, ev.clip.ry1, &clip_rle);
            } else {
                rasterize_path_to_rle(ev.clip.vec_path, vf->width, vf->height, &clip_rle);
            }
        }

        // Build Bezier paths per run
        int32_t nruns = ev.run_count < 24 ? ev.run_count : 24;
        for (int32_t ri = 0; ri < nruns; ri++) {
            const SyllableRun& r = ev.runs[ri];
            run_paths[ri].init(64);
            run_x0[ri] = pen_x;
            if (r.draw_mode > 0) {
                parse_ass_drawing(r.text, r.text_len, anchor_x, anchor_y,
                                  r.scale_x, r.scale_y, r.draw_mode, &run_paths[ri]);
                run_x1[ri] = (float)vf->width;
            } else {
                for (int32_t k = 0; k < r.text_len; k++) {
                    pen_x += append_glyph_outline(r.text[k], pen_x, anchor_y, font_size,
                                                  r.scale_x, r.scale_y, &run_paths[ri]);
                }
                run_x1[ri] = pen_x;
            }
        }

        // Pass 1: Drop shadows & Outlines (rendered behind fills)
        for (int32_t ri = 0; ri < nruns; ri++) {
            const SyllableRun& r = ev.runs[ri];
            rasterize_path_to_rle(run_paths[ri], vf->width, vf->height, &fill_rle);
            rasterize_stroked_to_rle(run_paths[ri], r.border_w, vf->width, vf->height, &stroke_rle);

            const RleImage& base_for_shad = (r.border_w > 0.1f) ? stroke_rle : fill_rle;
            if (r.shadow_d > 0.1f) {
                int32_t sd = (int32_t)floorf(r.shadow_d + 0.5f);
                blur_offset_rle(base_for_shad, sd, sd, (int32_t)r.blur_r + 1, &shad_rle);
                const RleImage* final_shad = &shad_rle;
                if (ev.clip.active) {
                    apply_clip_mask_rle(shad_rle, clip_rle, ev.clip.inverse, &masked_rle);
                    final_shad = &masked_rle;
                }
                composite_rle_solid_simd(vf, *final_shad, r.back, 0, vf->width);
                span_stats += (uint64_t)final_shad->span_count;
            }

            if (r.border_w > 0.1f) {
                bool show_outline = true;
                if (r.kara_mode == KaraMode::Outline && time_cs < r.start_cs) {
                    show_outline = false;
                }
                if (show_outline) {
                    const RleImage* final_stroke = &stroke_rle;
                    if (ev.clip.active) {
                        apply_clip_mask_rle(stroke_rle, clip_rle, ev.clip.inverse, &masked_rle);
                        final_stroke = &masked_rle;
                    }
                    composite_rle_solid_simd(vf, *final_stroke, r.outline, 0, vf->width);
                    span_stats += (uint64_t)final_stroke->span_count;
                }
            }
        }

        // Pass 2: Primary / Karaoke Fill
        for (int32_t ri = 0; ri < nruns; ri++) {
            const SyllableRun& r = ev.runs[ri];
            rasterize_path_to_rle(run_paths[ri], vf->width, vf->height, &fill_rle);
            const RleImage* final_fill = &fill_rle;
            if (ev.clip.active) {
                apply_clip_mask_rle(fill_rle, clip_rle, ev.clip.inverse, &masked_rle);
                final_fill = &masked_rle;
            }
            span_stats += (uint64_t)final_fill->span_count;

            if (r.kara_mode == KaraMode::Sweep && r.dur_cs > 0) {
                float u = (float)(time_cs - r.start_cs) / (float)r.dur_cs;
                if (u <= 0.0f) {
                    composite_rle_solid_simd(vf, *final_fill, r.secondary, 0, vf->width);
                } else if (u >= 1.0f) {
                    composite_rle_solid_simd(vf, *final_fill, r.primary, 0, vf->width);
                } else {
                    int32_t split_x = (int32_t)floorf(run_x0[ri] + (run_x1[ri] - run_x0[ri]) * u + 0.5f);
                    composite_rle_solid_simd(vf, *final_fill, r.primary, 0, split_x);
                    composite_rle_solid_simd(vf, *final_fill, r.secondary, split_x, vf->width);
                }
            } else if (r.kara_mode == KaraMode::Hard) {
                Color c = (time_cs >= r.start_cs) ? r.primary : r.secondary;
                composite_rle_solid_simd(vf, *final_fill, c, 0, vf->width);
            } else {
                composite_rle_solid_simd(vf, *final_fill, r.primary, 0, vf->width);
            }
        }
    }
    return span_stats;
}

} // namespace ass
