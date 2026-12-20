#include "cavlc.hpp"
#include "glorp_shim.h"

namespace cavlc {

static inline int bit_len_u32(uint32_t v) {
    int bits = 0;
    while (v != 0) {
        bits++;
        v >>= 1;
    }
    return bits;
}

void init_cavlc_tables(CavlcTables &t) {
    // 1. Build 2-stage coeff_token LUTs for VLC0, VLC1, VLC2
    for (int tbl = 0; tbl < 3; tbl++) {
        CoeffTokenLut &lut = t.coeff_lut[tbl];
        for (int i = 0; i < 1024; i++) {
            lut.fast[i] = {0, 0};
        }
        lut.extra_count = 0;

        for (int tc = 0; tc <= 16; tc++) {
            int max_t1 = (tc < 3) ? tc : 3;
            for (int t1 = 0; t1 <= max_t1; t1++) {
                VlcCode vc = COEFF_TOKEN_VLC[tbl][tc][t1];
                if (vc.len == 0) continue;
                uint8_t sym = static_cast<uint8_t>((tc << 2) | t1);
                if (vc.len <= 10) {
                    int shift = 10 - vc.len;
                    uint32_t base = vc.code << shift;
                    uint32_t span = 1u << shift;
                    for (uint32_t s = 0; s < span; s++) {
                        lut.fast[base + s] = {sym, vc.len};
                    }
                } else {
                    lut.extra[lut.extra_count++] = {vc.code, vc.len, sym};
                }
            }
        }
    }

    // 2. Build 9-bit full prefix LUTs for total_zeros (TotalCoeff = 1..15)
    for (int tc_idx = 0; tc_idx < 15; tc_idx++) {
        SmallVlcLut &lut = t.tz_lut[tc_idx];
        for (int i = 0; i < 512; i++) {
            lut.fast[i] = {0, 0};
        }
        int max_tz = 15 - tc_idx;
        for (int tz = 0; tz <= max_tz; tz++) {
            VlcCode vc = TOTAL_ZEROS_VLC[tc_idx][tz];
            if (vc.len == 0) continue;
            int shift = 9 - vc.len;
            uint32_t base = vc.code << shift;
            uint32_t span = 1u << shift;
            for (uint32_t s = 0; s < span; s++) {
                lut.fast[base + s] = {static_cast<uint8_t>(tz), vc.len};
            }
        }
    }

    // 3. Build 7-bit primary + extra LUTs for run_before (zerosLeft = 1..7)
    for (int zl_idx = 0; zl_idx < 7; zl_idx++) {
        RunBeforeLut &lut = t.rb_lut[zl_idx];
        for (int i = 0; i < 128; i++) {
            lut.fast[i] = {0, 0};
        }
        lut.extra_count = 0;
        int max_run = (zl_idx < 6) ? (zl_idx + 1) : 14;
        for (int r = 0; r <= max_run; r++) {
            VlcCode vc = RUN_BEFORE_VLC[zl_idx][r];
            if (vc.len == 0) continue;
            if (vc.len <= 7) {
                int shift = 7 - vc.len;
                uint32_t base = vc.code << shift;
                uint32_t span = 1u << shift;
                for (uint32_t s = 0; s < span; s++) {
                    lut.fast[base + s] = {static_cast<uint8_t>(r), vc.len};
                }
            } else {
                lut.extra[lut.extra_count++] = {vc.code, vc.len, static_cast<uint8_t>(r)};
            }
        }
    }
}

void BitWriter::write_ue(uint32_t code_num) {
    uint32_t val = code_num + 1u;
    int len = bit_len_u32(val);
    int leading_zeros = len - 1;
    if (leading_zeros > 0) {
        write_bits(0u, leading_zeros);
    }
    write_bits(val, len);
}

void BitWriter::write_se(int32_t val) {
    uint32_t code_num = (val <= 0)
        ? static_cast<uint32_t>(-2 * val)
        : static_cast<uint32_t>(2 * val - 1);
    write_ue(code_num);
}

uint32_t BitReader::read_ue() {
    int leading_zeros = count_leading_zeros();
    if (leading_zeros == 0) return 0;
    uint32_t suffix = read_bits(leading_zeros);
    return ((1u << leading_zeros) - 1u) + suffix;
}

int32_t BitReader::read_se() {
    uint32_t code_num = read_ue();
    if (code_num == 0) return 0;
    int32_t mag = static_cast<int32_t>((code_num + 1u) >> 1);
    return (code_num & 1u) ? mag : -mag;
}

void NeighborTable::init(int mb_w, int mb_h) {
    width_4x4_ = mb_w * 4;
    height_4x4_ = mb_h * 4;
    size_t n = static_cast<size_t>(width_4x4_ * height_4x4_);
    nz_grid_ = static_cast<uint8_t *>(glorp_malloc(n));
    clear();
}

void NeighborTable::clear() {
    size_t n = static_cast<size_t>(width_4x4_ * height_4x4_);
    for (size_t i = 0; i < n; i++) {
        nz_grid_[i] = 0;
    }
}

int NeighborTable::compute_nc(int mb_x, int mb_y, int blk_idx) const {
    int x = mb_x * 4 + BLK4X4_X[blk_idx];
    int y = mb_y * 4 + BLK4X4_Y[blk_idx];
    bool avail_a = (x > 0);
    bool avail_b = (y > 0);
    int nA = avail_a ? nz_grid_[y * width_4x4_ + (x - 1)] : 0;
    int nB = avail_b ? nz_grid_[(y - 1) * width_4x4_ + x] : 0;
    if (avail_a && avail_b) {
        return (nA + nB + 1) >> 1;
    } else if (avail_a) {
        return nA;
    } else if (avail_b) {
        return nB;
    }
    return 0;
}

void NeighborTable::set_nz(int mb_x, int mb_y, int blk_idx, uint8_t nz) {
    int x = mb_x * 4 + BLK4X4_X[blk_idx];
    int y = mb_y * 4 + BLK4X4_Y[blk_idx];
    nz_grid_[y * width_4x4_ + x] = nz;
}

void cavlc_encode_4x4(BitWriter &bw, const int16_t coeffs[16], int nC) {
    int16_t levels[16];
    uint8_t runs[16];
    int total_coeff = 0;
    int trailing_ones = 0;
    int last_nz = -1;

    // Scan in forward zigzag order, collecting levels & zero runs
    int zero_run = 0;
    for (int i = 0; i < 16; i++) {
        int16_t c = coeffs[ZIGZAG_4X4[i]];
        if (c != 0) {
            levels[total_coeff] = c;
            runs[total_coeff] = static_cast<uint8_t>(zero_run);
            total_coeff++;
            zero_run = 0;
            last_nz = i;
        } else {
            zero_run++;
        }
    }

    // Count trailing +/-1s from highest frequency down
    for (int i = total_coeff - 1; i >= 0 && trailing_ones < 3; i--) {
        if (levels[i] == 1 || levels[i] == -1) {
            trailing_ones++;
        } else {
            break;
        }
    }

    // 1. Write coeff_token
    if (nC >= 8) {
        if (total_coeff == 0) {
            bw.write_bits(0b000011u, 6);
        } else {
            uint32_t flc = static_cast<uint32_t>(((total_coeff - 1) << 2) | trailing_ones);
            bw.write_bits(flc, 6);
        }
    } else {
        int tbl = (nC < 2) ? 0 : ((nC < 4) ? 1 : 2);
        VlcCode vc = COEFF_TOKEN_VLC[tbl][total_coeff][trailing_ones];
        bw.write_bits(vc.code, vc.len);
    }

    if (total_coeff == 0) return;

    // 2. Trailing ones sign flags (reverse order)
    for (int i = 0; i < trailing_ones; i++) {
        int16_t c = levels[total_coeff - 1 - i];
        bw.write_bits((c < 0) ? 1u : 0u, 1);
    }

    // 3. Remaining coefficient levels (reverse order)
    int suffix_len = (total_coeff > 10 && trailing_ones < 3) ? 1 : 0;
    for (int i = total_coeff - 1 - trailing_ones; i >= 0; i--) {
        int32_t val = levels[i];
        int32_t abs_val = (val < 0) ? -val : val;
        uint32_t level_code = static_cast<uint32_t>((abs_val - 1) * 2 + (val < 0 ? 1 : 0));
        if (i == total_coeff - 1 - trailing_ones && trailing_ones < 3) {
            level_code -= 2u;
        }

        uint32_t esc_thresh = 15u << suffix_len;
        if (suffix_len == 0) {
            if (level_code < 14u) {
                bw.write_zeros_then_one(static_cast<int>(level_code));
            } else if (level_code < 30u) {
                bw.write_zeros_then_one(14);
                bw.write_bits(level_code - 14u, 4);
            } else {
                bw.write_zeros_then_one(15);
                bw.write_bits(level_code - 30u, 12);
            }
        } else {
            if (level_code < esc_thresh) {
                uint32_t prefix = level_code >> suffix_len;
                uint32_t suffix = level_code & ((1u << suffix_len) - 1u);
                bw.write_zeros_then_one(static_cast<int>(prefix));
                bw.write_bits(suffix, suffix_len);
            } else {
                bw.write_zeros_then_one(15);
                bw.write_bits(level_code - esc_thresh, 12);
            }
        }

        if (suffix_len == 0) {
            suffix_len = 1;
        }
        if (abs_val > (3 << (suffix_len - 1)) && suffix_len < 6) {
            suffix_len++;
        }
    }

    // 4. total_zeros (if TotalCoeff < 16)
    int total_zeros = (last_nz + 1) - total_coeff;
    if (total_coeff < 16) {
        VlcCode tz_vc = TOTAL_ZEROS_VLC[total_coeff - 1][total_zeros];
        bw.write_bits(tz_vc.code, tz_vc.len);
    }

    // 5. run_before in reverse order
    int zeros_left = total_zeros;
    for (int i = total_coeff - 1; i >= 1 && zeros_left > 0; i--) {
        uint8_t run = runs[i];
        int zl_idx = (zeros_left < 7 ? zeros_left : 7) - 1;
        VlcCode rb_vc = RUN_BEFORE_VLC[zl_idx][run];
        bw.write_bits(rb_vc.code, rb_vc.len);
        zeros_left -= run;
    }
}

bool cavlc_decode_4x4(
    BitReader &br,
    const CavlcTables &tables,
    int16_t coeffs[16],
    int nC,
    uint8_t &out_total_coeff
) {
    for (int i = 0; i < 16; i++) coeffs[i] = 0;

    int total_coeff = 0;
    int trailing_ones = 0;

    // 1. Decode coeff_token
    if (nC >= 8) {
        uint32_t flc = br.read_bits(6);
        if (flc == 0b000011u) {
            total_coeff = 0;
            trailing_ones = 0;
        } else {
            total_coeff = static_cast<int>((flc >> 2) + 1u);
            trailing_ones = static_cast<int>(flc & 3u);
        }
    } else {
        int tbl = (nC < 2) ? 0 : ((nC < 4) ? 1 : 2);
        const CoeffTokenLut &lut = tables.coeff_lut[tbl];
        uint32_t peek10 = br.peek_bits(10);
        LutEntry e = lut.fast[peek10];
        if (e.len > 0) {
            br.consume_bits(e.len);
            total_coeff = e.sym >> 2;
            trailing_ones = e.sym & 3;
        } else {
            bool matched = false;
            uint32_t peek17 = br.peek_bits(17);
            for (uint8_t k = 0; k < lut.extra_count; k++) {
                const LongEntry &le = lut.extra[k];
                uint32_t top = peek17 >> (17 - le.len);
                if (top == le.code) {
                    br.consume_bits(le.len);
                    total_coeff = le.sym >> 2;
                    trailing_ones = le.sym & 3;
                    matched = true;
                    break;
                }
            }
            if (!matched) return false;
        }
    }

    out_total_coeff = static_cast<uint8_t>(total_coeff);
    if (total_coeff == 0) return true;

    int16_t levels[16];

    // 2. Trailing ones signs
    for (int i = 0; i < trailing_ones; i++) {
        uint32_t sign = br.read_bits(1);
        levels[total_coeff - 1 - i] = sign ? -1 : 1;
    }

    // 3. Remaining levels
    int suffix_len = (total_coeff > 10 && trailing_ones < 3) ? 1 : 0;
    for (int i = total_coeff - 1 - trailing_ones; i >= 0; i--) {
        int level_prefix = br.count_leading_zeros();
        int level_suffix_size = suffix_len;
        if (level_prefix == 14 && suffix_len == 0) {
            level_suffix_size = 4;
        } else if (level_prefix >= 15) {
            level_suffix_size = 12;
        }

        uint32_t level_suffix = (level_suffix_size > 0) ? br.read_bits(level_suffix_size) : 0u;
        uint32_t level_code = (static_cast<uint32_t>(level_prefix) << suffix_len) + level_suffix;
        if (level_prefix >= 15 && suffix_len == 0) {
            level_code += 15u;
        }
        if (i == total_coeff - 1 - trailing_ones && trailing_ones < 3) {
            level_code += 2u;
        }

        int32_t abs_val;
        int16_t val;
        if ((level_code & 1u) == 0u) {
            abs_val = static_cast<int32_t>((level_code + 2u) >> 1);
            val = static_cast<int16_t>(abs_val);
        } else {
            abs_val = static_cast<int32_t>((level_code + 1u) >> 1);
            val = static_cast<int16_t>(-abs_val);
        }
        levels[i] = val;

        if (suffix_len == 0) {
            suffix_len = 1;
        }
        if (abs_val > (3 << (suffix_len - 1)) && suffix_len < 6) {
            suffix_len++;
        }
    }

    // 4. total_zeros
    int total_zeros = 0;
    if (total_coeff < 16) {
        const SmallVlcLut &tz_lut = tables.tz_lut[total_coeff - 1];
        uint32_t peek9 = br.peek_bits(9);
        LutEntry e = tz_lut.fast[peek9];
        if (e.len == 0) return false;
        br.consume_bits(e.len);
        total_zeros = e.sym;
    }

    // 5. run_before
    uint8_t runs[16];
    int zeros_left = total_zeros;
    for (int i = total_coeff - 1; i >= 1; i--) {
        if (zeros_left > 0) {
            int zl_idx = (zeros_left < 7 ? zeros_left : 7) - 1;
            const RunBeforeLut &rb_lut = tables.rb_lut[zl_idx];
            uint32_t peek7 = br.peek_bits(7);
            LutEntry e = rb_lut.fast[peek7];
            uint8_t r = 0;
            if (e.len > 0) {
                br.consume_bits(e.len);
                r = e.sym;
            } else {
                bool matched = false;
                uint32_t peek11 = br.peek_bits(11);
                for (uint8_t k = 0; k < rb_lut.extra_count; k++) {
                    const LongEntry &le = rb_lut.extra[k];
                    uint32_t top = peek11 >> (11 - le.len);
                    if (top == le.code) {
                        br.consume_bits(le.len);
                        r = le.sym;
                        matched = true;
                        break;
                    }
                }
                if (!matched) return false;
            }
            runs[i] = r;
            zeros_left -= r;
        } else {
            runs[i] = 0;
        }
    }
    runs[0] = static_cast<uint8_t>(zeros_left);

    // Reconstruct 4x4 block in zigzag order
    int coeff_num = 0;
    for (int i = 0; i < total_coeff; i++) {
        coeff_num += runs[i];
        if (coeff_num >= 16) return false;
        coeffs[ZIGZAG_4X4[coeff_num]] = levels[i];
        coeff_num++;
    }
    return true;
}

} // namespace cavlc
