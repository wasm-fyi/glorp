module filter;

import types;

fn void synthesize_image(uint scene_id, char* rgba) {
    for (uint y = 0; y < types::IMG_H; y++) {
        for (uint x = 0; x < types::IMG_W; x++) {
            uint idx = (y * types::IMG_W + x) * 4;
            char r = 0;
            char g = 0;
            char b = 0;
            char a = 255;

            if (scene_id == 0) {
                // Smooth multi-tone gradient + radial glow (favors Paeth / Avg)
                int dx = (int)x - 64;
                int dy = (int)y - 64;
                int r2 = dx * dx + dy * dy;
                int glow = r2 < 2500 ? (2500 - r2) / 25 : 0;
                int vr = (int)(x * 2) + glow;
                int vg = (int)(y * 2) + glow / 2;
                int vb = (int)(255 - ((x + y) & 255)) + glow / 3;
                r = (char)(vr > 255 ? 255 : vr);
                g = (char)(vg > 255 ? 255 : vg);
                b = (char)(vb > 255 ? 255 : vb);
            } else if (scene_id == 1) {
                // Sharp UI window panels and scanline-coherent horizontal/vertical bars
                if (x >= 16 && x < 112 && y >= 16 && y < 112) {
                    if (y < 28) {
                        r = 42; g = 98; b = 185;
                    } else if ((x >= 24 && x < 60 && y >= 40 && y < 96)) {
                        r = 235; g = 238; b = 244;
                    } else if (x >= 68 && x < 104 && y >= 40 && y < 96) {
                        r = ((x + y) & 8) != 0 ? 210 : 180;
                        g = 120;
                        b = 85;
                    } else {
                        r = 245; g = 246; b = 248;
                    }
                } else {
                    r = 32; g = 36; b = 44;
                }
            } else {
                // Textured checkerboard + procedural deterministic micro-noise
                uint h = (x * 73856093) ^ (y * 19349663) ^ 0x9E3779B9;
                h = (h ^ (h >> 13)) * 0x85EBCA6B;
                uint chk = ((x >> 3) ^ (y >> 3)) & 1;
                r = (char)(chk != 0 ? (180 + (h & 31)) : (48 + (h & 31)));
                g = (char)(chk != 0 ? (140 + ((h >> 8) & 31)) : (96 + ((h >> 8) & 31)));
                b = (char)(chk != 0 ? (60 + ((h >> 16) & 31)) : (176 + ((h >> 16) & 31)));
                a = (char)(200 + ((h >> 24) & 55));
            }

            rgba[idx + 0] = r;
            rgba[idx + 1] = g;
            rgba[idx + 2] = b;
            rgba[idx + 3] = a;
        }
    }
}

fn int paeth_predictor(int a, int b, int c) @inline {
    int p = a + b - c;
    int pa = p - a;
    if (pa < 0) pa = -pa;
    int pb = p - b;
    if (pb < 0) pb = -pb;
    int pc = p - c;
    if (pc < 0) pc = -pc;
    if (pa <= pb && pa <= pc) return a;
    if (pb <= pc) return b;
    return c;
}

// Compute SAD of a 512-byte filtered scanline treating each byte as signed (-128..127)
// using 16-byte SIMD vector lanes.
fn uint simd_scanline_sad(char* buf) {
    uint total = 0;
    for (uint off = 0; off < types::STRIDE; off += 16) {
        types::Vec16i8 v = *(types::Vec16i8*)&buf[off];
        // Branchless abs in 16x i8 lanes: mask = v >> 7; abs = (v ^ mask) - mask
        types::Vec16i8 mask = v >> 7;
        types::Vec16i8 av = (v ^ mask) - mask;
        // Widen and sum 16 lanes
        for (int i = 0; i < 16; i++) {
            total += (uint)(char)av[i];
        }
    }
    return total;
}

// Encode full RGBA image with adaptive SIMD128 PNG filtering (None, Sub, Up, Avg, Paeth).
fn void encode_png_filtered_simd(
    char* rgba,
    char* encoded,
    uint[5]* filter_counts
) {
    char[types::STRIDE] zero_row;
    char[types::STRIDE] cand_none;
    char[types::STRIDE] cand_sub;
    char[types::STRIDE] cand_up;
    char[types::STRIDE] cand_avg;
    char[types::STRIDE] cand_paeth;

    for (uint i = 0; i < types::STRIDE; i++) {
        zero_row[i] = 0;
    }
    for (int f = 0; f < 5; f++) {
        (*filter_counts)[f] = 0;
    }

    for (uint y = 0; y < types::IMG_H; y++) {
        char* cur = &rgba[y * types::STRIDE];
        char* prev = y == 0 ? &zero_row[0] : &rgba[(y - 1) * types::STRIDE];

        // 0: None & 2: Up in 16-byte SIMD chunks
        for (uint off = 0; off < types::STRIDE; off += 16) {
            types::Vec16u8 vc = *(types::Vec16u8*)&cur[off];
            types::Vec16u8 vp = *(types::Vec16u8*)&prev[off];
            *(types::Vec16u8*)&cand_none[off] = vc;
            *(types::Vec16u8*)&cand_up[off] = vc - vp;
        }

        // 1: Sub (first 4 bytes have left=0; remaining bytes use 16-byte SIMD chunks)
        for (uint i = 0; i < 4; i++) {
            cand_sub[i] = cur[i];
        }
        for (uint off = 4; off < types::STRIDE - 12; off += 16) {
            types::Vec16u8 vc = *(types::Vec16u8*)&cur[off];
            types::Vec16u8 vl = *(types::Vec16u8*)&cur[off - 4];
            *(types::Vec16u8*)&cand_sub[off] = vc - vl;
        }
        for (uint off = types::STRIDE - 12; off < types::STRIDE; off++) {
            cand_sub[off] = cur[off] - cur[off - 4];
        }

        // 3: Avg & 4: Paeth
        for (uint i = 0; i < 4; i++) {
            int a = 0;
            int b = (int)prev[i];
            int c = 0;
            cand_avg[i] = (char)((int)cur[i] - ((a + b) >> 1));
            cand_paeth[i] = (char)((int)cur[i] - paeth_predictor(a, b, c));
        }

        // Vectorized 8-lane i16 Paeth & Avg over the scanline body
        for (uint off = 4; off + 8 <= types::STRIDE; off += 8) {
            types::Vec8i16 vc;
            types::Vec8i16 va;
            types::Vec8i16 vb;
            types::Vec8i16 vcc;
            for (uint k = 0; k < 8; k++) {
                vc[k] = (short)cur[off + k];
                va[k] = (short)cur[off + k - 4];
                vb[k] = (short)prev[off + k];
                vcc[k] = (short)prev[off + k - 4];
            }
            types::Vec8i16 vavg = vc - ((va + vb) >> 1);

            types::Vec8i16 vp = va + vb - vcc;
            types::Vec8i16 dpa = vp - va;
            types::Vec8i16 dpb = vp - vb;
            types::Vec8i16 dpc = vp - vcc;
            for (uint k = 0; k < 8; k++) {
                if (dpa[k] < 0) dpa[k] = -dpa[k];
                if (dpb[k] < 0) dpb[k] = -dpb[k];
                if (dpc[k] < 0) dpc[k] = -dpc[k];
                short pred;
                if (dpa[k] <= dpb[k] && dpa[k] <= dpc[k]) {
                    pred = va[k];
                } else if (dpb[k] <= dpc[k]) {
                    pred = vb[k];
                } else {
                    pred = vcc[k];
                }
                cand_avg[off + k] = (char)vavg[k];
                cand_paeth[off + k] = (char)(vc[k] - pred);
            }
        }
        for (uint off = ((types::STRIDE - 4) & ~7u) + 4; off < types::STRIDE; off++) {
            int a = (int)cur[off - 4];
            int b = (int)prev[off];
            int c = (int)prev[off - 4];
            cand_avg[off] = (char)((int)cur[off] - ((a + b) >> 1));
            cand_paeth[off] = (char)((int)cur[off] - paeth_predictor(a, b, c));
        }

        // Select filter with minimum SIMD SAD
        uint best_sad = simd_scanline_sad(&cand_none[0]);
        uint best_type = 0;
        char* best_buf = &cand_none[0];

        uint s_sub = simd_scanline_sad(&cand_sub[0]);
        if (s_sub < best_sad) { best_sad = s_sub; best_type = 1; best_buf = &cand_sub[0]; }

        uint s_up = simd_scanline_sad(&cand_up[0]);
        if (s_up < best_sad) { best_sad = s_up; best_type = 2; best_buf = &cand_up[0]; }

        uint s_avg = simd_scanline_sad(&cand_avg[0]);
        if (s_avg < best_sad) { best_sad = s_avg; best_type = 3; best_buf = &cand_avg[0]; }

        uint s_paeth = simd_scanline_sad(&cand_paeth[0]);
        if (s_paeth < best_sad) { best_sad = s_paeth; best_type = 4; best_buf = &cand_paeth[0]; }

        (*filter_counts)[best_type]++;

        char* out_row = &encoded[y * (types::STRIDE + 1)];
        out_row[0] = (char)best_type;
        for (uint off = 0; off < types::STRIDE; off += 16) {
            *(types::Vec16u8*)&out_row[1 + off] = *(types::Vec16u8*)&best_buf[off];
        }
    }
}

fn void decode_png_filtered(char* encoded, char* decoded) {
    char[types::STRIDE] zero_row;
    for (uint i = 0; i < types::STRIDE; i++) {
        zero_row[i] = 0;
    }

    for (uint y = 0; y < types::IMG_H; y++) {
        char* in_row = &encoded[y * (types::STRIDE + 1)];
        char ftype = in_row[0];
        char* fdata = &in_row[1];
        char* cur = &decoded[y * types::STRIDE];
        char* prev = y == 0 ? &zero_row[0] : &decoded[(y - 1) * types::STRIDE];

        if (ftype == 0) {
            for (uint off = 0; off < types::STRIDE; off += 16) {
                *(types::Vec16u8*)&cur[off] = *(types::Vec16u8*)&fdata[off];
            }
        } else if (ftype == 1) {
            for (uint i = 0; i < 4; i++) cur[i] = fdata[i];
            for (uint i = 4; i < types::STRIDE; i++) {
                cur[i] = (char)(fdata[i] + cur[i - 4]);
            }
        } else if (ftype == 2) {
            for (uint off = 0; off < types::STRIDE; off += 16) {
                types::Vec16u8 vf = *(types::Vec16u8*)&fdata[off];
                types::Vec16u8 vp = *(types::Vec16u8*)&prev[off];
                *(types::Vec16u8*)&cur[off] = vf + vp;
            }
        } else if (ftype == 3) {
            for (uint i = 0; i < 4; i++) {
                int avg = (int)prev[i] >> 1;
                cur[i] = (char)((int)fdata[i] + avg);
            }
            for (uint i = 4; i < types::STRIDE; i++) {
                int avg = ((int)cur[i - 4] + (int)prev[i]) >> 1;
                cur[i] = (char)((int)fdata[i] + avg);
            }
        } else {
            for (uint i = 0; i < 4; i++) {
                int p = paeth_predictor(0, (int)prev[i], 0);
                cur[i] = (char)((int)fdata[i] + p);
            }
            for (uint i = 4; i < types::STRIDE; i++) {
                int p = paeth_predictor((int)cur[i - 4], (int)prev[i], (int)prev[i - 4]);
                cur[i] = (char)((int)fdata[i] + p);
            }
        }
    }
}
