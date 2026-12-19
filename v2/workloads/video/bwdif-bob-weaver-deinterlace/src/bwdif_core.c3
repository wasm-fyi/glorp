module bwdif_core;

import types;
import spatial_edge;

fn types::Int4 simd_abs_i4(types::Int4 v) @inline {
    types::Int4 zero = { 0, 0, 0, 0 };
    types::Int4 neg = zero - v;
    // Element-wise max(v, -v)
    types::Int4 res;
    res[0] = v[0] < 0 ? neg[0] : v[0];
    res[1] = v[1] < 0 ? neg[1] : v[1];
    res[2] = v[2] < 0 ? neg[2] : v[2];
    res[3] = v[3] < 0 ? neg[3] : v[3];
    return res;
}

fn types::Int4 simd_clamp_u8(types::Int4 v) @inline {
    types::Int4 res;
    for (int k = 0; k < 4; k++) {
        int val = v[k];
        if (val < 0) { val = 0; }
        else if (val > 255) { val = 255; }
        res[k] = val;
    }
    return res;
}

fn types::Int4 load_u8_x4(char* p) @inline {
    types::Int4 v;
    v[0] = (int)p[0];
    v[1] = (int)p[1];
    v[2] = (int)p[2];
    v[3] = (int)p[3];
    return v;
}

// BWDIF cubic temporal-spatial filter pass on one missing scanline `y`
// Uses 4-field history (`prev2`, `prev`, `cur`, `next`) plus `next2` lookahead,
// SIMD128 `Int4` arithmetic, and sign-extended `Short8` mask blending.
fn void bwdif_filter_line_simd(
    types::BwdifWorkspace* ws,
    char* prev2,
    char* prev,
    char* cur,
    char* next,
    char* next2,
    char* dst,
    int w,
    int h,
    int y,
    bool collect_metrics
) {
    spatial_edge::predict_spatial_line(cur, w, h, y, &ws.spatial_line[0]);

    int y_m1 = y - 1; if (y_m1 < 0) y_m1 = 0;
    int y_p1 = y + 1; if (y_p1 >= h) y_p1 = h - 1;
    int y_m2 = y - 2; if (y_m2 < 0) y_m2 = y;
    int y_p2 = y + 2; if (y_p2 >= h) y_p2 = y;

    char* p_row    = prev + y * w;
    char* n_row    = next + y * w;
    char* c_m1     = cur + y_m1 * w;
    char* c_p1     = cur + y_p1 * w;
    char* p2_m1    = prev2 + y_m1 * w;
    char* p2_p1    = prev2 + y_p1 * w;
    char* n2_m1    = next2 + y_m1 * w;
    char* n2_p1    = next2 + y_p1 * w;
    char* p_m2     = prev + y_m2 * w;
    char* p_p2     = prev + y_p2 * w;
    char* n_m2     = next + y_m2 * w;
    char* n_p2     = next + y_p2 * w;
    char* dst_row  = dst + y * w;

    types::Int4 v_lf0 = { types::COEF_LF_0, types::COEF_LF_0, types::COEF_LF_0, types::COEF_LF_0 };
    types::Int4 v_lf1 = { types::COEF_LF_1, types::COEF_LF_1, types::COEF_LF_1, types::COEF_LF_1 };
    types::Int4 v_hf0 = { types::COEF_HF_0, types::COEF_HF_0, types::COEF_HF_0, types::COEF_HF_0 };
    types::Int4 v_hf1 = { types::COEF_HF_1, types::COEF_HF_1, types::COEF_HF_1, types::COEF_HF_1 };
    types::Int4 v_hf2 = { types::COEF_HF_2, types::COEF_HF_2, types::COEF_HF_2, types::COEF_HF_2 };
    types::Int4 v_sp0 = { types::COEF_SP_0, types::COEF_SP_0, types::COEF_SP_0, types::COEF_SP_0 };
    types::Int4 v_sp1 = { types::COEF_SP_1, types::COEF_SP_1, types::COEF_SP_1, types::COEF_SP_1 };
    types::Int4 v_round = { 1 << 12, 1 << 12, 1 << 12, 1 << 12 };

    int x = 0;
    for (; x + 3 < w; x += 4) {
        types::Int4 c_val = load_u8_x4(p_row + x);
        types::Int4 e_val = load_u8_x4(n_row + x);
        types::Int4 d_val = (c_val + e_val) >> 1;

        types::Int4 b_val = (load_u8_x4(p_m2 + x) + load_u8_x4(n_m2 + x)) >> 1;
        types::Int4 f_val = (load_u8_x4(p_p2 + x) + load_u8_x4(n_p2 + x)) >> 1;
        types::Int4 c_up  = load_u8_x4(c_m1 + x);
        types::Int4 c_dn  = load_u8_x4(c_p1 + x);

        types::Int4 sp;
        sp[0] = ws.spatial_line[x + 0];
        sp[1] = ws.spatial_line[x + 1];
        sp[2] = ws.spatial_line[x + 2];
        sp[3] = ws.spatial_line[x + 3];

        // Temporal difference metrics (BWDIF 5-field diff0/diff1/diff2, parity-matched)
        types::Int4 tdiff0 = simd_abs_i4(c_val - e_val) >> 1;
        types::Int4 tdiff1 = (simd_abs_i4(load_u8_x4(p2_m1 + x) - c_up) + simd_abs_i4(load_u8_x4(p2_p1 + x) - c_dn)) >> 1;
        types::Int4 tdiff2 = (simd_abs_i4(load_u8_x4(n2_m1 + x) - c_up) + simd_abs_i4(load_u8_x4(n2_p1 + x) - c_dn)) >> 1;

        // BWDIF cubic spatial-temporal blend calculation
        // fd = (COEF_LF[0] * (c_up + c_dn) - COEF_LF[1] * (b + f) ... )
        types::Int4 cubic_est = ((v_sp0 * (c_up + c_dn) - v_sp1 * (b_val + f_val)) + v_round) >> 13;
        types::Int4 fd_hf = ((v_hf0 * (b_val + f_val) + v_hf1 * d_val - v_hf2 * (c_up + c_dn)) + v_round) >> 13;
        types::Int4 interp = (sp + cubic_est + fd_hf) >> 1;

        // Clamp motion diff against spatial/temporal bounds
        for (int k = 0; k < 4; k++) {
            int d0 = tdiff0[k];
            int d1 = tdiff1[k];
            int d2 = tdiff2[k];
            int diff = types::max_i32(d0, types::max_i32(d1, d2));

            int dc = d_val[k];
            int cup = c_up[k];
            int cdn = c_dn[k];
            int max_v = types::max_i32(dc - cup, dc - cdn);
            int min_v = types::min_i32(dc - cup, dc - cdn);
            int max_bound = types::max_i32(diff, max_v);
            int min_bound = types::min_i32(-diff, min_v);
            if (max_bound < 0) max_bound = 0;
            if (min_bound > 0) min_bound = 0;

            // Motion-weighted soft blend mask in [0..256]: 0 = pure weave (d_val), 256 = pure bob (sp)
            int motion = types::min_i32(256, diff * 6);
            int weave_c = types::clamp_u8(dc + ((interp[k] - dc) >> 2));
            if (weave_c > dc + max_bound) weave_c = dc + max_bound;
            if (weave_c < dc + min_bound) weave_c = dc + min_bound;

            int bob_c = types::clamp_u8((sp[k] * 3 + cubic_est[k] + 2) >> 2);
            int blended = ((256 - motion) * weave_c + motion * bob_c + 128) >> 8;
            dst_row[x + k] = (char)types::clamp_u8(blended);
            ws.mask_line[x + k] = motion;

            if (collect_metrics) {
                if (motion < 24) { ws.metrics.weave_count++; }
                else if (motion > 200) { ws.metrics.bob_count++; }
                else { ws.metrics.blend_count++; }
                ws.metrics.motion_energy += (ulong)motion;
            }
        }
    }

    for (; x < w; x++) {
        int d0 = types::abs_i32((int)p_row[x] - (int)n_row[x]) >> 1;
        int dc = ((int)p_row[x] + (int)n_row[x]) >> 1;
        int motion = types::min_i32(256, d0 * 6);
        int blended = ((256 - motion) * dc + motion * ws.spatial_line[x] + 128) >> 8;
        dst_row[x] = (char)types::clamp_u8(blended);
    }
}

// Measures vertical combing metric across adjacent scanlines (y-1, y, y+1) using signed 16-bit deltas.
// Uses Short8 vector type to exercise sign-extension + simd128 operations.
fn ulong measure_combing_energy(char* plane, int w, int h) {
    ulong energy = 0;
    for (int y = 1; y < h - 1; y++) {
        char* r0 = plane + (y - 1) * w;
        char* r1 = plane + y * w;
        char* r2 = plane + (y + 1) * w;
        int x = 0;
        for (; x + 7 < w; x += 8) {
            types::Short8 v0;
            types::Short8 v1;
            types::Short8 v2;
            for (int k = 0; k < 8; k++) {
                v0[k] = (short)r0[x + k];
                v1[k] = (short)r1[x + k];
                v2[k] = (short)r2[x + k];
            }
            // Combing indicator: (r1 - r0) * (r1 - r2) when both have same sign & exceed threshold
            types::Short8 d_up = v1 - v0;
            types::Short8 d_dn = v1 - v2;
            for (int k = 0; k < 8; k++) {
                int prod = (int)d_up[k] * (int)d_dn[k];
                if (prod > 144) {
                    energy += (ulong)(prod >> 4);
                }
            }
        }
        for (; x < w; x++) {
            int du = (int)r1[x] - (int)r0[x];
            int dd = (int)r1[x] - (int)r2[x];
            int prod = du * dd;
            if (prod > 144) energy += (ulong)(prod >> 4);
        }
    }
    return energy;
}

fn void deinterlace_plane_bwdif(
    types::BwdifWorkspace* ws,
    char* prev2,
    char* prev,
    char* cur,
    char* next,
    char* next2,
    char* dst,
    int w,
    int h,
    int parity,
    bool collect_metrics
) {
    for (int y = 0; y < h; y++) {
        if ((y & 1) == parity) {
            // Active field scanline: copy verbatim from current field
            char* src_row = cur + y * w;
            char* dst_row = dst + y * w;
            for (int x = 0; x < w; x++) {
                dst_row[x] = src_row[x];
            }
        } else {
            bwdif_filter_line_simd(ws, prev2, prev, cur, next, next2, dst, w, h, y, collect_metrics);
        }
    }
}

// Deinterlaces the `cur` slot (age=2 in 4-field ring) using `[prev2=0, prev=1, cur=2, next=3]` + `next2`
fn void bwdif_deinterlace_current(types::BwdifWorkspace* ws) {
    types::FieldSlot* s_prev2 = types::ring_get(&ws.ring, 0);
    types::FieldSlot* s_prev  = types::ring_get(&ws.ring, 1);
    types::FieldSlot* s_cur   = types::ring_get(&ws.ring, 2);
    types::FieldSlot* s_next  = types::ring_get(&ws.ring, 3);

    int parity = s_cur.parity;

    // Naive weave baseline combing check (combining cur active lines + prev opposite lines)
    for (int y = 0; y < types::FRAME_H; y++) {
        char* src_row = ((y & 1) == parity) ? &s_cur.frame.y[y * types::FRAME_W] : &s_prev.frame.y[y * types::FRAME_W];
        char* dst_row = &ws.prog_out.y[y * types::FRAME_W];
        for (int x = 0; x < types::FRAME_W; x++) {
            dst_row[x] = src_row[x];
        }
    }
    ws.metrics.combing_before += measure_combing_energy(&ws.prog_out.y[0], types::FRAME_W, types::FRAME_H);

    // Full BWDIF Y + Cb + Cr deinterlacing
    deinterlace_plane_bwdif(
        ws,
        &s_prev2.frame.y[0], &s_prev.frame.y[0], &s_cur.frame.y[0],
        &s_next.frame.y[0], &ws.next2_frame.y[0], &ws.prog_out.y[0],
        types::FRAME_W, types::FRAME_H, parity, true
    );
    deinterlace_plane_bwdif(
        ws,
        &s_prev2.frame.cb[0], &s_prev.frame.cb[0], &s_cur.frame.cb[0],
        &s_next.frame.cb[0], &ws.next2_frame.cb[0], &ws.prog_out.cb[0],
        types::CHROMA_W, types::CHROMA_H, parity, false
    );
    deinterlace_plane_bwdif(
        ws,
        &s_prev2.frame.cr[0], &s_prev.frame.cr[0], &s_cur.frame.cr[0],
        &s_next.frame.cr[0], &ws.next2_frame.cr[0], &ws.prog_out.cr[0],
        types::CHROMA_W, types::CHROMA_H, parity, false
    );

    ws.metrics.combing_after += measure_combing_energy(&ws.prog_out.y[0], types::FRAME_W, types::FRAME_H);
}
