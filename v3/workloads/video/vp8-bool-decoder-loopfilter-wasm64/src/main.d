module main;

import bool_coder;
import transform;
import loopfilter;

@nogc nothrow:

enum int WIDTH = 96;
enum int HEIGHT = 64;
enum int MB_COLS = WIDTH / 16;  // 6
enum int MB_ROWS = HEIGHT / 16; // 4
enum int UV_W = WIDTH / 2;      // 48
enum int UV_H = HEIGHT / 2;     // 32

struct MbContext {
    ubyte y_nz; // 4-bit mask for bottom/right 4x4 luma blocks
    ubyte u_nz; // 2-bit mask
    ubyte v_nz; // 2-bit mask
    ubyte y2_nz;
}

private void synthesizeSourceFrame(int frame_idx, ubyte* y_out, ubyte* u_out, ubyte* v_out) {
    int t = frame_idx * 3;
    for (int y = 0; y < HEIGHT; y++) {
        for (int x = 0; x < WIDTH; x++) {
            int wave = ((x * 3 + y * 2 + t * 5) & 31) - 16;
            int val = 48 + (x * 140) / WIDTH + (y * 60) / HEIGHT + wave;
            int bx = x - (24 + frame_idx * 7);
            int by = y - (20 + frame_idx * 3);
            if (bx >= 0 && bx < 22 && by >= 0 && by < 18) {
                val = 195 + ((bx ^ by) & 15);
            }
            if (val < 16) val = 16;
            if (val > 235) val = 235;
            y_out[y * WIDTH + x] = cast(ubyte)val;
        }
    }
    for (int y = 0; y < UV_H; y++) {
        for (int x = 0; x < UV_W; x++) {
            int u = 112 + ((x + y + t) & 31);
            int v = 136 - ((x * 2 - y + t) & 31);
            u_out[y * UV_W + x] = cast(ubyte)u;
            v_out[y * UV_W + x] = cast(ubyte)v;
        }
    }
}

private short quantizeDiv(short v, short q) {
    if (v >= 0) return cast(short)(v / q);
    return cast(short)-((-v) / q);
}

private void encodeVp8Frame(int frame_idx, bool is_keyframe,
                            const(ubyte)* src_y, const(ubyte)* src_u, const(ubyte)* src_v,
                            const(ubyte)* ref_y, const(ubyte)* ref_u, const(ubyte)* ref_v,
                            const(CoefProbs)* cp, ubyte* bitstream, size_t cap, out size_t out_len,
                            short y_dc_q, short y_ac_q, short y2_dc_q, short y2_ac_q, short uv_dc_q, short uv_ac_q) {
    BoolEncoder be;
    be.init(bitstream, cap);

    // Frame header fields
    be.writeBool(128, is_keyframe ? 0 : 1);
    be.writeLiteral(24, 6); // filter_level
    be.writeLiteral(2, 3);  // sharpness

    MbContext[MB_COLS] above_ctx;
    MbContext left_ctx;

    // Scratch reconstructed strip for intra prediction fidelity during encoding
    ubyte[WIDTH * HEIGHT] rec_y = 128;
    ubyte[UV_W * UV_H] rec_u = 128;
    ubyte[UV_W * UV_H] rec_v = 128;

    for (int mby = 0; mby < MB_ROWS; mby++) {
        left_ctx = MbContext.init;
        for (int mbx = 0; mbx < MB_COLS; mbx++) {
            int ymode = (mbx + mby + frame_idx) & 3;
            int uvmode = (mbx * 3 + mby) & 3;
            bool is_inter = !is_keyframe && (((mbx + mby + frame_idx) & 1) == 1);
            int mvx = is_inter ? ((frame_idx * 2 - 4) + (mbx & 1)) : 0;
            int mvy = is_inter ? ((frame_idx - 2) + (mby & 1)) : 0;

            if (is_keyframe) {
                be.writeTree(VP8_KF_YMODE_TREE.ptr, VP8_KF_YMODE_PROBS.ptr, ymode);
                be.writeTree(VP8_UV_MODE_TREE.ptr, VP8_KF_UV_MODE_PROBS.ptr, uvmode);
            } else {
                be.writeBool(160, is_inter ? 1 : 0);
                if (is_inter) {
                    be.writeSigned(mvx, 5);
                    be.writeSigned(mvy, 5);
                } else {
                    be.writeTree(VP8_KF_YMODE_TREE.ptr, VP8_KF_YMODE_PROBS.ptr, ymode);
                    be.writeTree(VP8_UV_MODE_TREE.ptr, VP8_KF_UV_MODE_PROBS.ptr, uvmode);
                }
            }

            // Predict 16x16 luma
            ubyte* py = rec_y.ptr + (mby * 16) * WIDTH + mbx * 16;
            if (is_inter) {
                predictInterBlock(py, WIDTH, ref_y, WIDTH, WIDTH, HEIGHT, mbx * 16, mby * 16, 16, mvx, mvy);
            } else {
                predictIntraBlock(py, WIDTH, 16, mbx, mby, ymode);
            }

            // Forward DCT 16 4x4 luma blocks & extract Y2 DCs for 2nd-order WHT
            short[16][16] y_qblocks;
            short[16] y2_dc_in = 0;
            for (int sb = 0; sb < 16; sb++) {
                int sbx = sb & 3;
                int sby = sb >> 2;
                short[16] res = 0;
                short[16] dct = 0;
                for (int r = 0; r < 4; r++) {
                    for (int c = 0; c < 4; c++) {
                        int px = mbx * 16 + sbx * 4 + c;
                        int py_idx = mby * 16 + sby * 4 + r;
                        res[r * 4 + c] = cast(short)(cast(int)src_y[py_idx * WIDTH + px] - cast(int)py[(sby * 4 + r) * WIDTH + sbx * 4 + c]);
                    }
                }
                forwardDct4x4(res.ptr, dct.ptr);
                y2_dc_in[sb] = dct[0];
                y_qblocks[sb][0] = 0;
                for (int k = 1; k < 16; k++) {
                    y_qblocks[sb][k] = quantizeDiv(dct[k], y_ac_q);
                }
            }

            // 2nd-order WHT on Y2 DC coefficients
            short[16] y2_wht = 0;
            short[16] y2_qwht = 0;
            forwardWht4x4(y2_dc_in.ptr, y2_wht.ptr);
            y2_qwht[0] = quantizeDiv(y2_wht[0], y2_dc_q);
            for (int k = 1; k < 16; k++) y2_qwht[k] = quantizeDiv(y2_wht[k], y2_ac_q);

            int y2_ctx = (above_ctx[mbx].y2_nz + left_ctx.y2_nz);
            encodeBlockTokens(&be, cp, 1, 0, y2_ctx, y2_qwht.ptr);

            // Inverse WHT to update rec_y accurately
            short[16] y2_deq = 0;
            y2_deq[0] = cast(short)(y2_qwht[0] * y2_dc_q);
            for (int k = 1; k < 16; k++) y2_deq[k] = cast(short)(y2_qwht[k] * y2_ac_q);
            short[16] y2_inv = 0;
            inverseWht4x4(y2_deq.ptr, y2_inv.ptr);

            ubyte next_above_y_nz = 0;
            ubyte next_left_y_nz = 0;
            for (int sb = 0; sb < 16; sb++) {
                int sbx = sb & 3;
                int sby = sb >> 2;
                int a_nz = (above_ctx[mbx].y_nz >> sbx) & 1;
                int l_nz = (left_ctx.y_nz >> sby) & 1;
                // Wait: during loop, update local strip nz
                int ctx = a_nz + l_nz;
                encodeBlockTokens(&be, cp, 0, 1, ctx, y_qblocks[sb].ptr);
                int has_nz = 0;
                for (int k = 1; k < 16; k++) if (y_qblocks[sb][k] != 0) { has_nz = 1; break; }
                if (has_nz) {
                    if (sby == 3) next_above_y_nz |= cast(ubyte)(1 << sbx);
                    if (sbx == 3) next_left_y_nz |= cast(ubyte)(1 << sby);
                }

                short[16] deq = 0;
                deq[0] = y2_inv[sb];
                for (int k = 1; k < 16; k++) deq[k] = cast(short)(y_qblocks[sb][k] * y_ac_q);
                short[16] idct_res = 0;
                inverseDct4x4(deq.ptr, idct_res.ptr);
                addResidual4x4Simd(py + sby * 4 * WIDTH + sbx * 4, WIDTH, idct_res.ptr);
            }
            above_ctx[mbx].y_nz = next_above_y_nz;
            left_ctx.y_nz = next_left_y_nz;

            // Chroma U & V (each 2x2 of 4x4 blocks)
            ubyte* pu = rec_u.ptr + (mby * 8) * UV_W + mbx * 8;
            ubyte* pv = rec_v.ptr + (mby * 8) * UV_W + mbx * 8;
            if (is_inter) {
                predictInterBlock(pu, UV_W, ref_u, UV_W, UV_W, UV_H, mbx * 8, mby * 8, 8, mvx / 2, mvy / 2);
                predictInterBlock(pv, UV_W, ref_v, UV_W, UV_W, UV_H, mbx * 8, mby * 8, 8, mvx / 2, mvy / 2);
            } else {
                predictIntraBlock(pu, UV_W, 8, mbx, mby, uvmode);
                predictIntraBlock(pv, UV_W, 8, mbx, mby, uvmode);
            }

            for (int plane = 0; plane < 2; plane++) {
                const(ubyte)* src_p = plane == 0 ? src_u : src_v;
                ubyte* rec_p = plane == 0 ? pu : pv;
                for (int sb = 0; sb < 4; sb++) {
                    int sbx = sb & 1;
                    int sby = sb >> 1;
                    short[16] res = 0;
                    short[16] dct = 0;
                    short[16] qblk = 0;
                    for (int r = 0; r < 4; r++) {
                        for (int c = 0; c < 4; c++) {
                            int px = mbx * 8 + sbx * 4 + c;
                            int py_idx = mby * 8 + sby * 4 + r;
                            res[r * 4 + c] = cast(short)(cast(int)src_p[py_idx * UV_W + px] - cast(int)rec_p[(sby * 4 + r) * UV_W + sbx * 4 + c]);
                        }
                    }
                    forwardDct4x4(res.ptr, dct.ptr);
                    qblk[0] = quantizeDiv(dct[0], uv_dc_q);
                    for (int k = 1; k < 16; k++) qblk[k] = quantizeDiv(dct[k], uv_ac_q);
                    encodeBlockTokens(&be, cp, 2, 0, 0, qblk.ptr);

                    short[16] deq = 0;
                    deq[0] = cast(short)(qblk[0] * uv_dc_q);
                    for (int k = 1; k < 16; k++) deq[k] = cast(short)(qblk[k] * uv_ac_q);
                    short[16] idct_res = 0;
                    inverseDct4x4(deq.ptr, idct_res.ptr);
                    addResidual4x4Simd(rec_p + sby * 4 * UV_W + sbx * 4, UV_W, idct_res.ptr);
                }
            }
        }
    }

    out_len = be.finish();
}

private bool decodeVp8Frame(const(ubyte)* bitstream, size_t bs_len,
                            const(ubyte)* ref_y, const(ubyte)* ref_u, const(ubyte)* ref_v,
                            ubyte* out_y, ubyte* out_u, ubyte* out_v,
                            const(CoefProbs)* cp,
                            short y_dc_q, short y_ac_q, short y2_dc_q, short y2_ac_q, short uv_dc_q, short uv_ac_q) {
    BoolDecoder bd;
    bd.init(bitstream, bs_len);

    bool is_keyframe = (bd.readBool(128) == 0);
    int filter_level = bd.readLiteral(6);
    int sharpness = bd.readLiteral(3);
    if (filter_level != 24 || sharpness != 2) return false;

    MbContext[MB_COLS] above_ctx;
    MbContext left_ctx;

    for (int mby = 0; mby < MB_ROWS; mby++) {
        left_ctx = MbContext.init;
        for (int mbx = 0; mbx < MB_COLS; mbx++) {
            bool is_inter = false;
            int ymode = 0;
            int uvmode = 0;
            int mvx = 0, mvy = 0;

            if (is_keyframe) {
                ymode = bd.readTree(VP8_KF_YMODE_TREE.ptr, VP8_KF_YMODE_PROBS.ptr);
                uvmode = bd.readTree(VP8_UV_MODE_TREE.ptr, VP8_KF_UV_MODE_PROBS.ptr);
            } else {
                is_inter = (bd.readBool(160) != 0);
                if (is_inter) {
                    mvx = bd.readSigned(5);
                    mvy = bd.readSigned(5);
                } else {
                    ymode = bd.readTree(VP8_KF_YMODE_TREE.ptr, VP8_KF_YMODE_PROBS.ptr);
                    uvmode = bd.readTree(VP8_UV_MODE_TREE.ptr, VP8_KF_UV_MODE_PROBS.ptr);
                }
            }

            ubyte* py = out_y + (mby * 16) * WIDTH + mbx * 16;
            if (is_inter) {
                predictInterBlock(py, WIDTH, ref_y, WIDTH, WIDTH, HEIGHT, mbx * 16, mby * 16, 16, mvx, mvy);
            } else {
                predictIntraBlock(py, WIDTH, 16, mbx, mby, ymode);
            }

            // Decode 2nd-order Y2 WHT block
            short[16] y2_deq = 0;
            short[16] y2_inv = 0;
            int y2_ctx = above_ctx[mbx].y2_nz + left_ctx.y2_nz;
            decodeBlockTokens(&bd, cp, 1, 0, y2_ctx, y2_deq.ptr, y2_dc_q, y2_ac_q);
            inverseWht4x4(y2_deq.ptr, y2_inv.ptr);

            ubyte next_above_y_nz = 0;
            ubyte next_left_y_nz = 0;
            for (int sb = 0; sb < 16; sb++) {
                int sbx = sb & 3;
                int sby = sb >> 2;
                int a_nz = (above_ctx[mbx].y_nz >> sbx) & 1;
                int l_nz = (left_ctx.y_nz >> sby) & 1;
                short[16] blk = 0;
                int nz = decodeBlockTokens(&bd, cp, 0, 1, a_nz + l_nz, blk.ptr, y_dc_q, y_ac_q);
                if (nz != 0) {
                    if (sby == 3) next_above_y_nz |= cast(ubyte)(1 << sbx);
                    if (sbx == 3) next_left_y_nz |= cast(ubyte)(1 << sby);
                }
                blk[0] = y2_inv[sb];
                short[16] idct_res = 0;
                inverseDct4x4(blk.ptr, idct_res.ptr);
                addResidual4x4Simd(py + sby * 4 * WIDTH + sbx * 4, WIDTH, idct_res.ptr);
            }
            above_ctx[mbx].y_nz = next_above_y_nz;
            left_ctx.y_nz = next_left_y_nz;

            // Decode U & V chroma
            ubyte* pu = out_u + (mby * 8) * UV_W + mbx * 8;
            ubyte* pv = out_v + (mby * 8) * UV_W + mbx * 8;
            if (is_inter) {
                predictInterBlock(pu, UV_W, ref_u, UV_W, UV_W, UV_H, mbx * 8, mby * 8, 8, mvx / 2, mvy / 2);
                predictInterBlock(pv, UV_W, ref_v, UV_W, UV_W, UV_H, mbx * 8, mby * 8, 8, mvx / 2, mvy / 2);
            } else {
                predictIntraBlock(pu, UV_W, 8, mbx, mby, uvmode);
                predictIntraBlock(pv, UV_W, 8, mbx, mby, uvmode);
            }

            for (int plane = 0; plane < 2; plane++) {
                ubyte* dst_p = plane == 0 ? pu : pv;
                for (int sb = 0; sb < 4; sb++) {
                    int sbx = sb & 1;
                    int sby = sb >> 1;
                    short[16] blk = 0;
                    decodeBlockTokens(&bd, cp, 2, 0, 0, blk.ptr, uv_dc_q, uv_ac_q);
                    short[16] idct_res = 0;
                    inverseDct4x4(blk.ptr, idct_res.ptr);
                    addResidual4x4Simd(dst_p + sby * 4 * UV_W + sbx * 4, UV_W, idct_res.ptr);
                }
            }
        }
    }

    vp8LoopFilterFrame(out_y, out_u, out_v, WIDTH, HEIGHT, filter_level, sharpness);
    return true;
}

extern(C) ulong benchmark() {
    CoefProbs cp;
    initDefaultCoefProbs(&cp);

    ubyte[WIDTH * HEIGHT] src_y = 0;
    ubyte[UV_W * UV_H] src_u = 0;
    ubyte[UV_W * UV_H] src_v = 0;

    ubyte[WIDTH * HEIGHT] ref_y = 128;
    ubyte[UV_W * UV_H] ref_u = 128;
    ubyte[UV_W * UV_H] ref_v = 128;

    ubyte[WIDTH * HEIGHT] dec_y = 0;
    ubyte[UV_W * UV_H] dec_u = 0;
    ubyte[UV_W * UV_H] dec_v = 0;

    ubyte[16384] bitstream = 0;

    enum short Y_DC_Q = 4;
    enum short Y_AC_Q = 6;
    enum short Y2_DC_Q = 8;
    enum short Y2_AC_Q = 10;
    enum short UV_DC_Q = 5;
    enum short UV_AC_Q = 7;

    ulong hash = 14695981039346656037UL;

    for (int fi = 0; fi < 4; fi++) {
        synthesizeSourceFrame(fi, src_y.ptr, src_u.ptr, src_v.ptr);

        size_t bs_len = 0;
        encodeVp8Frame(fi, fi == 0, src_y.ptr, src_u.ptr, src_v.ptr,
                       ref_y.ptr, ref_u.ptr, ref_v.ptr, &cp,
                       bitstream.ptr, bitstream.length, bs_len,
                       Y_DC_Q, Y_AC_Q, Y2_DC_Q, Y2_AC_Q, UV_DC_Q, UV_AC_Q);

        if (!decodeVp8Frame(bitstream.ptr, bs_len,
                       ref_y.ptr, ref_u.ptr, ref_v.ptr,
                       dec_y.ptr, dec_u.ptr, dec_v.ptr, &cp,
                       Y_DC_Q, Y_AC_Q, Y2_DC_Q, Y2_AC_Q, UV_DC_Q, UV_AC_Q)) {
            return 0xBAD0_0001UL;
        }

        ulong fd = simdFrameDigest(dec_y.ptr, dec_u.ptr, dec_v.ptr, WIDTH, HEIGHT);
        hash = (hash ^ fd ^ cast(ulong)bs_len) * 1099511628211UL;

        // Update reference frame for next inter-frame
        ref_y[] = dec_y[];
        ref_u[] = dec_u[];
        ref_v[] = dec_v[];
    }

    return hash;
}
