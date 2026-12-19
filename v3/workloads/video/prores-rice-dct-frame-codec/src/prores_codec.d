module prores_codec;

import types;
import dct8x8;
import bitstream;
import rice_coder;

// Maximum 4 macroblocks per slice:
//   Y  = 4 * 4 = 16 blocks (8x8)
//   Cb = 4 * 2 = 8 blocks (8x8, 4:2:2)
//   Cr = 4 * 2 = 8 blocks (8x8, 4:2:2)
enum int MAX_Y_BLOCKS = SLICE_MBS * 4;
enum int MAX_C_BLOCKS = SLICE_MBS * 2;

private void encodeSliceWithQscale(
    const(ProResPlane)* src,
    const(DctTables)* dct,
    int mb_x0,
    int mb_y0,
    int mb_cnt,
    int qscale,
    ubyte* slice_buf,
    int* out_bytes
) {
    int[MAX_Y_BLOCKS * 64] qy;
    int[MAX_C_BLOCKS * 64] qcb;
    int[MAX_C_BLOCKS * 64] qcr;
    int[64] tmp_dct;

    // 1. Forward 8x8 DCT + Quantize Y (4 blocks per MB), Cb (2 blocks per MB), Cr (2 blocks per MB)
    for (int m = 0; m < mb_cnt; m++) {
        int px0 = (mb_x0 + m) * 16;
        int py0 = mb_y0 * 16;
        for (int b = 0; b < 4; b++) {
            int bx = (b & 1) * 8;
            int by = ((b >> 1) & 1) * 8;
            prores_fdct8x8_simd(&src.y[(py0 + by) * FRAME_W + (px0 + bx)],
                                FRAME_W, tmp_dct.ptr, dct.dct_basis.ptr);
            quantizeBlock(tmp_dct.ptr, PRORES_LUMA_QMAT.ptr, qscale, &qy[(m * 4 + b) * 64]);
        }

        int cx0 = (mb_x0 + m) * 8;
        int cy0 = py0;
        for (int b = 0; b < 2; b++) {
            int by = b * 8;
            prores_fdct8x8_simd(&src.cb[(cy0 + by) * CHROMA_W + cx0],
                                CHROMA_W, tmp_dct.ptr, dct.dct_basis.ptr);
            quantizeBlock(tmp_dct.ptr, PRORES_CHROMA_QMAT.ptr, qscale, &qcb[(m * 2 + b) * 64]);

            prores_fdct8x8_simd(&src.cr[(cy0 + by) * CHROMA_W + cx0],
                                CHROMA_W, tmp_dct.ptr, dct.dct_basis.ptr);
            quantizeBlock(tmp_dct.ptr, PRORES_CHROMA_QMAT.ptr, qscale, &qcr[(m * 2 + b) * 64]);
        }
    }

    // 2. Pack ProRes slice header + independent Y / Cb / Cr substreams
    BitWriter bw;
    bw.init(slice_buf, MAX_SLICE_BYTES);
    bw.putBits(6u, 3);                      // hdr_size = 6 bytes
    bw.putBits(0u, 5);                      // reserved
    bw.putBits(cast(uint)qscale, 8);        // slice qscale

    // Reserve 2+2 bytes for y_size and cb_size (byte-aligned header at [0..6))
    bw.putBits(0u, 16);
    bw.putBits(0u, 16);
    int hdr_bytes = bw.flush(); // 6 bytes

    // Encode Y plane
    BitWriter bw_y;
    bw_y.init(slice_buf + hdr_bytes, MAX_SLICE_BYTES - hdr_bytes);
    encodeDcCoeffs(&bw_y, qy.ptr, mb_cnt * 4);
    encodeAcCoeffs(&bw_y, qy.ptr, mb_cnt * 4);
    int y_bytes = bw_y.flush();

    // Encode Cb plane
    int off_cb = hdr_bytes + y_bytes;
    BitWriter bw_cb;
    bw_cb.init(slice_buf + off_cb, MAX_SLICE_BYTES - off_cb);
    encodeDcCoeffs(&bw_cb, qcb.ptr, mb_cnt * 2);
    encodeAcCoeffs(&bw_cb, qcb.ptr, mb_cnt * 2);
    int cb_bytes = bw_cb.flush();

    // Encode Cr plane
    int off_cr = off_cb + cb_bytes;
    BitWriter bw_cr;
    bw_cr.init(slice_buf + off_cr, MAX_SLICE_BYTES - off_cr);
    encodeDcCoeffs(&bw_cr, qcr.ptr, mb_cnt * 2);
    encodeAcCoeffs(&bw_cr, qcr.ptr, mb_cnt * 2);
    int cr_bytes = bw_cr.flush();

    // Patch y_size and cb_size into slice header
    slice_buf[2] = cast(ubyte)((y_bytes >> 8) & 0xFF);
    slice_buf[3] = cast(ubyte)(y_bytes & 0xFF);
    slice_buf[4] = cast(ubyte)((cb_bytes >> 8) & 0xFF);
    slice_buf[5] = cast(ubyte)(cb_bytes & 0xFF);

    if (bw_y.overflow || bw_cb.overflow || bw_cr.overflow) {
        *out_bytes = MAX_SLICE_BYTES + 1;
    } else {
        *out_bytes = hdr_bytes + y_bytes + cb_bytes + cr_bytes;
    }
}

private void decodeSliceFromBuffer(
    const(ubyte)* slice_buf,
    int slice_bytes,
    int mb_x0,
    int mb_y0,
    int mb_cnt,
    const(DctTables)* dct,
    ProResPlane* dst
) {
    int qscale = cast(int)slice_buf[1];
    int y_bytes = (cast(int)slice_buf[2] << 8) | cast(int)slice_buf[3];
    int cb_bytes = (cast(int)slice_buf[4] << 8) | cast(int)slice_buf[5];
    int hdr_bytes = 6;
    int cr_bytes = slice_bytes - hdr_bytes - y_bytes - cb_bytes;

    int[MAX_Y_BLOCKS * 64] qy;
    int[MAX_C_BLOCKS * 64] qcb;
    int[MAX_C_BLOCKS * 64] qcr;
    int[64] tmp_dct;

    BitReader br_y;
    br_y.init(slice_buf + hdr_bytes, y_bytes);
    decodeDcCoeffs(&br_y, qy.ptr, mb_cnt * 4);
    decodeAcCoeffs(&br_y, qy.ptr, mb_cnt * 4, y_bytes * 8, 0);

    BitReader br_cb;
    br_cb.init(slice_buf + hdr_bytes + y_bytes, cb_bytes);
    decodeDcCoeffs(&br_cb, qcb.ptr, mb_cnt * 2);
    decodeAcCoeffs(&br_cb, qcb.ptr, mb_cnt * 2, cb_bytes * 8, 0);

    BitReader br_cr;
    br_cr.init(slice_buf + hdr_bytes + y_bytes + cb_bytes, cr_bytes);
    decodeDcCoeffs(&br_cr, qcr.ptr, mb_cnt * 2);
    decodeAcCoeffs(&br_cr, qcr.ptr, mb_cnt * 2, cr_bytes * 8, 0);

    for (int m = 0; m < mb_cnt; m++) {
        int px0 = (mb_x0 + m) * 16;
        int py0 = mb_y0 * 16;
        for (int b = 0; b < 4; b++) {
            int bx = (b & 1) * 8;
            int by = ((b >> 1) & 1) * 8;
            dequantizeBlock(&qy[(m * 4 + b) * 64], PRORES_LUMA_QMAT.ptr, qscale, tmp_dct.ptr);
            prores_idct8x8_simd(tmp_dct.ptr,
                                &dst.y[(py0 + by) * FRAME_W + (px0 + bx)],
                                FRAME_W, dct.idct_basis.ptr);
        }

        int cx0 = (mb_x0 + m) * 8;
        int cy0 = py0;
        for (int b = 0; b < 2; b++) {
            int by = b * 8;
            dequantizeBlock(&qcb[(m * 2 + b) * 64], PRORES_CHROMA_QMAT.ptr, qscale, tmp_dct.ptr);
            prores_idct8x8_simd(tmp_dct.ptr,
                                &dst.cb[(cy0 + by) * CHROMA_W + cx0],
                                CHROMA_W, dct.idct_basis.ptr);

            dequantizeBlock(&qcr[(m * 2 + b) * 64], PRORES_CHROMA_QMAT.ptr, qscale, tmp_dct.ptr);
            prores_idct8x8_simd(tmp_dct.ptr,
                                &dst.cr[(cy0 + by) * CHROMA_W + cx0],
                                CHROMA_W, dct.idct_basis.ptr);
        }
    }
}

ulong encodeAndDecodeFrame(
    int frameIdx,
    const(ProResPlane)* src,
    ProResPlane* dst,
    const(DctTables)* dct,
    CodecStats* stats
) {
    ubyte[MAX_SLICE_BYTES] slice_buf;
    SliceEntry[NUM_SLICES] table;
    int target_slice_bytes = 1100;
    ulong frame_bs_hash = 14695981039346656037UL;

    // Encode all 24 independent slices with per-slice qscale rate-control & store in multi-memory
    int s_idx = 0;
    for (int mby = 0; mby < MB_ROWS; mby++) {
        for (int sx = 0; sx < SLICES_PER_ROW; sx++) {
            int mbx = sx * SLICE_MBS;
            int chosen_q = 4;
            int chosen_bytes = 0;
            // Rate-control qscale search (ProRes HQ/422 target budget)
            for (int q = 3; q <= 24; q += 3) {
                int sz = 0;
                encodeSliceWithQscale(src, dct, mbx, mby, SLICE_MBS, q, slice_buf.ptr, &sz);
                chosen_q = q;
                chosen_bytes = sz;
                if (sz <= target_slice_bytes) {
                    break;
                }
            }

            ulong slot = cast(ulong)(frameIdx * NUM_SLICES + s_idx);
            prores_mm_write_slice(slot, slice_buf.ptr, cast(ulong)chosen_bytes);
            frame_bs_hash ^= XXH64(slice_buf.ptr, cast(size_t)chosen_bytes, 0x50524F52UL + slot);
            frame_bs_hash *= 1099511628211UL;

            table[s_idx] = SliceEntry(mbx, mby, SLICE_MBS, chosen_q, chosen_bytes, slot);
            stats.total_encoded_bytes += cast(ulong)chosen_bytes;
            stats.total_slices++;
            s_idx++;
        }
    }

    // Decode every slice independently back from secondary memory $slice_mem
    for (int i = 0; i < NUM_SLICES; i++) {
        prores_mm_read_slice(table[i].mm_slot, slice_buf.ptr, cast(ulong)table[i].byte_size);
        decodeSliceFromBuffer(slice_buf.ptr, table[i].byte_size,
                              table[i].mb_x, table[i].mb_y, table[i].mb_count, dct, dst);
    }

    // Accumulate 10-bit MSE distortion metrics
    double ym = 0.0;
    for (int i = 0; i < FRAME_W * FRAME_H; i++) {
        double d = cast(double)(dst.y[i] - src.y[i]);
        ym += d * d;
    }
    double cm = 0.0;
    for (int i = 0; i < CHROMA_W * CHROMA_H; i++) {
        double db = cast(double)(dst.cb[i] - src.cb[i]);
        double dr = cast(double)(dst.cr[i] - src.cr[i]);
        cm += db * db + dr * dr;
    }
    stats.y_mse_sum += ym / cast(double)(FRAME_W * FRAME_H);
    stats.c_mse_sum += cm / cast(double)(2 * CHROMA_W * CHROMA_H);

    return frame_bs_hash;
}
