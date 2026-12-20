module remap_simd;

import kb_model;

alias Int4 = int[<4>];
alias Short8 = short[<8>];

fn Int4 load_rgba_i4(char* p) @inline {
    Int4 v;
    v[0] = (int)p[0];
    v[1] = (int)p[1];
    v[2] = (int)p[2];
    v[3] = (int)p[3];
    return v;
}

// High-throughput Q16.16 fixed-point bilinear remap using C3 SIMD128 `Int4` vectors
// and `Short8` sign-extended fractional corner weights.
fn void remap_bilinear_simd(kb_model::UndistortWorkspace* ws) {
    char* src = &ws.src_rgba[0];
    char* dst = &ws.dst_rgba[0];
    int stride = kb_model::WIDTH * 4;
    Int4 v_round = { 32768, 32768, 32768, 32768 };

    for (int i = 0; i < kb_model::PIXELS; i++) {
        kb_model::WarpEntry e = ws.warp_lut[i];
        int out_off = i * 4;

        if (e.valid == 0) {
            dst[out_off + 0] = 0;
            dst[out_off + 1] = 0;
            dst[out_off + 2] = 0;
            dst[out_off + 3] = 255;
            continue;
        }

        // Sign-extended short fractional weights in [0..256]
        Short8 fw;
        fw[0] = e.frac_x;
        fw[1] = e.frac_y;
        fw[2] = (short)256 - e.frac_x;
        fw[3] = (short)256 - e.frac_y;
        fw[4] = 0; fw[5] = 0; fw[6] = 0; fw[7] = 0;

        int fx = (int)fw[0];
        int fy = (int)fw[1];
        int ix = (int)fw[2];
        int iy = (int)fw[3];

        Int4 w00 = { ix * iy, ix * iy, ix * iy, ix * iy };
        Int4 w10 = { fx * iy, fx * iy, fx * iy, fx * iy };
        Int4 w01 = { ix * fy, ix * fy, ix * fy, ix * fy };
        Int4 w11 = { fx * fy, fx * fy, fx * fy, fx * fy };

        int b0 = e.base_offset;
        Int4 p00 = load_rgba_i4(src + b0);
        Int4 p10 = load_rgba_i4(src + b0 + 4);
        Int4 p01 = load_rgba_i4(src + b0 + stride);
        Int4 p11 = load_rgba_i4(src + b0 + stride + 4);

        Int4 acc = (p00 * w00 + p10 * w10 + p01 * w01 + p11 * w11 + v_round) >> 16;

        dst[out_off + 0] = kb_model::clamp_u8(acc[0]);
        dst[out_off + 1] = kb_model::clamp_u8(acc[1]);
        dst[out_off + 2] = kb_model::clamp_u8(acc[2]);
        dst[out_off + 3] = 255;
    }
}
