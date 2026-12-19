#include "bc7_codec.hpp"
#include "bc7_tables.hpp"
#include "bc7_simd.hpp"

#include <string.h>

namespace bc7 {

namespace {

struct BitWriter {
    uint64_t lo = 0;
    uint64_t hi = 0;
    int pos = 0;

    void write(uint32_t val, int bits) {
        for (int b = 0; b < bits; b++) {
            uint64_t bit = static_cast<uint64_t>((val >> b) & 1u);
            if (pos < 64) {
                lo |= (bit << pos);
            } else {
                hi |= (bit << (pos - 64));
            }
            pos++;
        }
    }

    void finish(uint8_t out16[16]) const {
        memcpy(out16, &lo, 8);
        memcpy(out16 + 8, &hi, 8);
    }
};

struct BitReader {
    uint64_t lo;
    uint64_t hi;
    int pos = 0;

    explicit BitReader(const uint8_t in16[16]) {
        memcpy(&lo, in16, 8);
        memcpy(&hi, in16 + 8, 8);
    }

    uint32_t read(int bits) {
        uint32_t v = 0;
        for (int b = 0; b < bits; b++) {
            uint64_t bit = (pos < 64) ? ((lo >> pos) & 1ULL) : ((hi >> (pos - 64)) & 1ULL);
            v |= (static_cast<uint32_t>(bit) << b);
            pos++;
        }
        return v;
    }
};

inline uint8_t quantize_chan(int32_t val, int bits) {
    if (val < 0) val = 0;
    if (val > 255) val = 255;
    if (bits >= 8) return static_cast<uint8_t>(val);
    int32_t levels = (1 << bits) - 1;
    int32_t q = (val * levels + 127) / 255;
    if (q < 0) q = 0;
    if (q > levels) q = levels;
    return static_cast<uint8_t>(q);
}

inline uint8_t quantize_chan_pbit(int32_t val, int cbits, uint8_t pbit) {
    if (val < 0) val = 0;
    if (val > 255) val = 255;
    int total_bits = cbits + 1;
    int32_t best_q = 0;
    int32_t best_err = 0x7FFFFFFF;
    int32_t max_q = (1 << cbits) - 1;
    for (int32_t q = 0; q <= max_q; q++) {
        uint8_t combined = static_cast<uint8_t>((q << 1) | (pbit & 1u));
        int32_t rec = unquantize(combined, static_cast<uint8_t>(total_bits));
        int32_t err = (rec - val) * (rec - val);
        if (err < best_err) {
            best_err = err;
            best_q = q;
        }
    }
    return static_cast<uint8_t>(best_q);
}

void build_palette(const uint8_t e0[4], const uint8_t e1[4], int num_levels,
                   bool has_alpha, uint8_t* out_pal) {
    const uint8_t* wtab = (num_levels == 4) ? kWeights2 : (num_levels == 8 ? kWeights3 : kWeights4);
    for (int l = 0; l < num_levels; l++) {
        uint8_t w = wtab[l];
        out_pal[l * 4 + 0] = interpolate_chan(e0[0], e1[0], w);
        out_pal[l * 4 + 1] = interpolate_chan(e0[1], e1[1], w);
        out_pal[l * 4 + 2] = interpolate_chan(e0[2], e1[2], w);
        out_pal[l * 4 + 3] = has_alpha ? interpolate_chan(e0[3], e1[3], w) : 255;
    }
}

void get_partition_and_anchors(int mode, uint8_t part_id, uint8_t part16[16], int anchors[3]) {
    const int subsets = kModes[mode].subsets;
    anchors[0] = 0;
    anchors[1] = -1;
    anchors[2] = -1;
    if (subsets == 1) {
        memset(part16, 0, 16);
    } else if (subsets == 2) {
        memcpy(part16, kPartition2[part_id], 16);
        anchors[1] = kAnchor2[part_id];
    } else {
        memcpy(part16, kPartition3[part_id], 16);
        anchors[1] = kAnchor3_1[part_id];
        anchors[2] = kAnchor3_2[part_id];
    }
}

inline bool is_anchor(int px, int subset, const int anchors[3]) {
    return px == anchors[subset];
}

// Refine endpoints along coordinate axes + p-bits for a subset
void refine_subset_endpoints(const uint8_t* orig64, const uint8_t part16[16], uint8_t subset,
                             int cbits, int abits, bool has_alpha,
                             bool has_ep_pbit, bool has_sp_pbit, int anchor_px,
                             int idx_bits,
                             uint8_t q_ep0[4], uint8_t q_ep1[4], uint8_t pbit[2],
                             uint8_t out_idx16[16]) {
    const int num_levels = 1 << idx_bits;
    const SubsetFit fit = fit_subset_pca_relaxed(orig64, part16, subset, has_alpha);

    uint32_t best_err = 0xFFFFFFFFu;
    uint8_t best_e0[4] = {0}, best_e1[4] = {0}, best_p[2] = {0, 0};
    uint8_t best_idx[16] = {0};

    int p_combos = has_ep_pbit ? 4 : (has_sp_pbit ? 2 : 1);
    int chans = has_alpha ? 4 : 3;

    for (int pc = 0; pc < p_combos; pc++) {
        uint8_t p0 = has_ep_pbit ? static_cast<uint8_t>(pc & 1) : (has_sp_pbit ? static_cast<uint8_t>(pc & 1) : 0);
        uint8_t p1 = has_ep_pbit ? static_cast<uint8_t>((pc >> 1) & 1) : p0;

        uint8_t qe0[4] = {0}, qe1[4] = {0};
        uint8_t de0[4] = {255, 255, 255, 255}, de1[4] = {255, 255, 255, 255};

        for (int c = 0; c < chans; c++) {
            int bits = (c == 3) ? abits : cbits;
            if (has_ep_pbit || has_sp_pbit) {
                qe0[c] = quantize_chan_pbit(fit.min_rgba[c], bits, p0);
                qe1[c] = quantize_chan_pbit(fit.max_rgba[c], bits, p1);
                de0[c] = unquantize(static_cast<uint8_t>((qe0[c] << 1) | p0), static_cast<uint8_t>(bits + 1));
                de1[c] = unquantize(static_cast<uint8_t>((qe1[c] << 1) | p1), static_cast<uint8_t>(bits + 1));
            } else {
                qe0[c] = quantize_chan(fit.min_rgba[c], bits);
                qe1[c] = quantize_chan(fit.max_rgba[c], bits);
                de0[c] = unquantize(qe0[c], static_cast<uint8_t>(bits));
                de1[c] = unquantize(qe1[c], static_cast<uint8_t>(bits));
            }
        }

        uint8_t pal[16 * 4];
        uint8_t tmp_idx[16] = {0};
        build_palette(de0, de1, num_levels, has_alpha, pal);
        uint32_t err = quantize_subset_relaxed(orig64, part16, subset, pal, num_levels, has_alpha, tmp_idx);

        // Coordinate-descent refinement of quantized endpoints (2 passes)
        for (int pass = 0; pass < 2; pass++) {
            for (int ep = 0; ep < 2; ep++) {
                uint8_t* qe = (ep == 0) ? qe0 : qe1;
                uint8_t* de = (ep == 0) ? de0 : de1;
                uint8_t pb = (ep == 0) ? p0 : p1;
                for (int c = 0; c < chans; c++) {
                    int bits = (c == 3) ? abits : cbits;
                    int max_q = (1 << bits) - 1;
                    int orig_q = qe[c];
                    for (int delta = -1; delta <= 1; delta += 2) {
                        int cand_q = orig_q + delta;
                        if (cand_q < 0 || cand_q > max_q) continue;
                        qe[c] = static_cast<uint8_t>(cand_q);
                        if (has_ep_pbit || has_sp_pbit) {
                            de[c] = unquantize(static_cast<uint8_t>((cand_q << 1) | pb), static_cast<uint8_t>(bits + 1));
                        } else {
                            de[c] = unquantize(static_cast<uint8_t>(cand_q), static_cast<uint8_t>(bits));
                        }
                        build_palette(de0, de1, num_levels, has_alpha, pal);
                        uint8_t cand_idx[16] = {0};
                        uint32_t cerr = quantize_subset_relaxed(orig64, part16, subset, pal, num_levels, has_alpha, cand_idx);
                        if (cerr < err) {
                            err = cerr;
                            orig_q = cand_q;
                            memcpy(tmp_idx, cand_idx, 16);
                        } else {
                            qe[c] = static_cast<uint8_t>(orig_q);
                            if (has_ep_pbit || has_sp_pbit) {
                                de[c] = unquantize(static_cast<uint8_t>((orig_q << 1) | pb), static_cast<uint8_t>(bits + 1));
                            } else {
                                de[c] = unquantize(static_cast<uint8_t>(orig_q), static_cast<uint8_t>(bits));
                            }
                        }
                    }
                }
            }
        }

        if (err < best_err) {
            best_err = err;
            memcpy(best_e0, qe0, 4);
            memcpy(best_e1, qe1, 4);
            best_p[0] = p0;
            best_p[1] = p1;
            memcpy(best_idx, tmp_idx, 16);
        }
    }

    // Enforce anchor MSB == 0 by swapping endpoints and flipping indices if needed
    const uint8_t msb_mask = static_cast<uint8_t>(1 << (idx_bits - 1));
    if (anchor_px >= 0 && (best_idx[anchor_px] & msb_mask) != 0) {
        for (int c = 0; c < 4; c++) {
            uint8_t t = best_e0[c];
            best_e0[c] = best_e1[c];
            best_e1[c] = t;
        }
        uint8_t tp = best_p[0];
        best_p[0] = best_p[1];
        best_p[1] = tp;
        const uint8_t max_i = static_cast<uint8_t>(num_levels - 1);
        for (int p = 0; p < 16; p++) {
            if (part16[p] == subset) {
                best_idx[p] = static_cast<uint8_t>(max_i - best_idx[p]);
            }
        }
    }

    memcpy(q_ep0, best_e0, 4);
    memcpy(q_ep1, best_e1, 4);
    pbit[0] = best_p[0];
    pbit[1] = best_p[1];
    for (int p = 0; p < 16; p++) {
        if (part16[p] == subset) out_idx16[p] = best_idx[p];
    }
}

void pack_mode_012367(int mode, uint8_t part_id,
                      const uint8_t q_ep0[3][4], const uint8_t q_ep1[3][4],
                      const uint8_t pbits[3][2], const uint8_t idx16[16],
                      uint8_t out16[16]) {
    const ModeDesc& md = kModes[mode];
    BitWriter bw;
    bw.write(1u << mode, mode + 1);
    if (md.partition_bits > 0) {
        bw.write(part_id, md.partition_bits);
    }

    const int chans = (md.alpha_bits > 0) ? 4 : 3;
    for (int c = 0; c < chans; c++) {
        int bits = (c == 3) ? md.alpha_bits : md.color_bits;
        for (int s = 0; s < md.subsets; s++) {
            bw.write(q_ep0[s][c], bits);
            bw.write(q_ep1[s][c], bits);
        }
    }

    if (md.endpoint_pbits) {
        for (int s = 0; s < md.subsets; s++) {
            bw.write(pbits[s][0], 1);
            bw.write(pbits[s][1], 1);
        }
    } else if (md.shared_pbits) {
        for (int s = 0; s < md.subsets; s++) {
            bw.write(pbits[s][0], 1);
        }
    }

    uint8_t part16[16];
    int anchors[3];
    get_partition_and_anchors(mode, part_id, part16, anchors);

    for (int p = 0; p < 16; p++) {
        int s = part16[p];
        int bits = is_anchor(p, s, anchors) ? (md.index_bits - 1) : md.index_bits;
        bw.write(idx16[p], bits);
    }
    bw.finish(out16);
}

// Fast heuristic score to pick top partition candidates before full coordinate refinement
uint32_t quick_partition_score(const uint8_t orig64[64], const uint8_t* part16, int subsets, bool has_alpha) {
    uint32_t total_var = 0;
    int chans = has_alpha ? 4 : 3;
    for (int s = 0; s < subsets; s++) {
        int32_t bmin[4] = {255, 255, 255, 255};
        int32_t bmax[4] = {0, 0, 0, 0};
        int32_t cnt = 0;
        for (int p = 0; p < 16; p++) {
            if (part16[p] != s) continue;
            cnt++;
            for (int c = 0; c < chans; c++) {
                int32_t v = orig64[p * 4 + c];
                if (v < bmin[c]) bmin[c] = v;
                if (v > bmax[c]) bmax[c] = v;
            }
        }
        uint32_t span = 0;
        for (int c = 0; c < chans; c++) {
            uint32_t d = static_cast<uint32_t>(bmax[c] - bmin[c]);
            span += d * d;
        }
        total_var += span * static_cast<uint32_t>(cnt);
    }
    return total_var;
}

void pick_top_partitions(const uint8_t orig64[64], int mode, int top_k, uint8_t* out_parts) {
    const ModeDesc& md = kModes[mode];
    const int num_parts = 1 << md.partition_bits;
    const bool has_alpha = (md.alpha_bits > 0);
    uint32_t scores[64];
    uint8_t ids[64];
    for (int p = 0; p < num_parts; p++) {
        const uint8_t* pt = (md.subsets == 2) ? kPartition2[p] : kPartition3[p];
        scores[p] = quick_partition_score(orig64, pt, md.subsets, has_alpha);
        ids[p] = static_cast<uint8_t>(p);
    }
    for (int k = 0; k < top_k && k < num_parts; k++) {
        int best_i = k;
        for (int j = k + 1; j < num_parts; j++) {
            if (scores[j] < scores[best_i]) best_i = j;
        }
        if (best_i != k) {
            uint32_t ts = scores[k]; scores[k] = scores[best_i]; scores[best_i] = ts;
            uint8_t ti = ids[k]; ids[k] = ids[best_i]; ids[best_i] = ti;
        }
        out_parts[k] = ids[k];
    }
}

void encode_mode_45(const uint8_t orig64[64], int mode, uint8_t out_block16[16], uint32_t& out_ssd) {
    const ModeDesc& md = kModes[mode];
    uint32_t best_ssd = 0xFFFFFFFFu;
    uint8_t best_block[16] = {0};

    uint8_t rotated[64];
    uint8_t part16[16];
    memset(part16, 0, 16);

    const int idxsel_limit = (mode == 4) ? 2 : 1;
    for (int rot = 0; rot < 4; rot++) {
        rotate_block_relaxed(orig64, rotated, rot);

        // Separate RGB block (with alpha=255) and 1-channel A block (replicated into RGB)
        uint8_t rgb_only[64];
        uint8_t alpha_only[64];
        for (int p = 0; p < 16; p++) {
            rgb_only[p * 4 + 0] = rotated[p * 4 + 0];
            rgb_only[p * 4 + 1] = rotated[p * 4 + 1];
            rgb_only[p * 4 + 2] = rotated[p * 4 + 2];
            rgb_only[p * 4 + 3] = 255;

            uint8_t a = rotated[p * 4 + 3];
            alpha_only[p * 4 + 0] = a;
            alpha_only[p * 4 + 1] = a;
            alpha_only[p * 4 + 2] = a;
            alpha_only[p * 4 + 3] = 255;
        }

        for (int idxsel = 0; idxsel < idxsel_limit; idxsel++) {
            int c_idx_bits = (mode == 4 && idxsel == 1) ? 3 : 2;
            int a_idx_bits = (mode == 4 && idxsel == 0) ? 3 : 2;

            uint8_t q_rgb0[4] = {0}, q_rgb1[4] = {0}, p_dummy[2] = {0};
            uint8_t q_a0[4] = {0}, q_a1[4] = {0};
            uint8_t c_idx[16] = {0}, a_idx[16] = {0};

            refine_subset_endpoints(rgb_only, part16, 0, md.color_bits, 0, false,
                                    false, false, 0, c_idx_bits,
                                    q_rgb0, q_rgb1, p_dummy, c_idx);
            refine_subset_endpoints(alpha_only, part16, 0, md.alpha_bits, 0, false,
                                    false, false, 0, a_idx_bits,
                                    q_a0, q_a1, p_dummy, a_idx);

            BitWriter bw;
            bw.write(1u << mode, mode + 1);
            bw.write(static_cast<uint32_t>(rot), 2);
            if (mode == 4) bw.write(static_cast<uint32_t>(idxsel), 1);

            for (int c = 0; c < 3; c++) {
                bw.write(q_rgb0[c], md.color_bits);
                bw.write(q_rgb1[c], md.color_bits);
            }
            bw.write(q_a0[0], md.alpha_bits);
            bw.write(q_a1[0], md.alpha_bits);

            if (mode == 4) {
                const uint8_t* idx2 = (idxsel == 0) ? c_idx : a_idx;
                const uint8_t* idx3 = (idxsel == 0) ? a_idx : c_idx;
                for (int p = 0; p < 16; p++) bw.write(idx2[p], p == 0 ? 1 : 2);
                for (int p = 0; p < 16; p++) bw.write(idx3[p], p == 0 ? 2 : 3);
            } else {
                for (int p = 0; p < 16; p++) bw.write(c_idx[p], p == 0 ? 1 : 2);
                for (int p = 0; p < 16; p++) bw.write(a_idx[p], p == 0 ? 1 : 2);
            }

            uint8_t cand_block[16];
            uint8_t dec64[64];
            bw.finish(cand_block);
            decode_block(cand_block, dec64);
            uint32_t ssd = block_ssd_relaxed(orig64, dec64);
            if (ssd < best_ssd) {
                best_ssd = ssd;
                memcpy(best_block, cand_block, 16);
            }
        }
    }

    memcpy(out_block16, best_block, 16);
    out_ssd = best_ssd;
}

} // namespace

void decode_block(const uint8_t block16[16], uint8_t out_rgba64[64]) {
    BitReader br(block16);
    int mode = -1;
    for (int m = 0; m < 8; m++) {
        if (br.read(1) != 0) {
            mode = m;
            break;
        }
    }
    if (mode < 0) {
        memset(out_rgba64, 0, 64);
        return;
    }

    const ModeDesc& md = kModes[mode];
    uint8_t part_id = 0;
    if (md.partition_bits > 0) part_id = static_cast<uint8_t>(br.read(md.partition_bits));
    uint8_t rot = 0;
    if (md.rotation_bits > 0) rot = static_cast<uint8_t>(br.read(md.rotation_bits));
    uint8_t idxsel = 0;
    if (md.index_sel_bits > 0) idxsel = static_cast<uint8_t>(br.read(md.index_sel_bits));

    uint8_t ep0[3][4] = {{0}}, ep1[3][4] = {{0}};
    for (int c = 0; c < 3; c++) {
        for (int s = 0; s < md.subsets; s++) {
            ep0[s][c] = static_cast<uint8_t>(br.read(md.color_bits));
            ep1[s][c] = static_cast<uint8_t>(br.read(md.color_bits));
        }
    }
    if (md.alpha_bits > 0) {
        for (int s = 0; s < md.subsets; s++) {
            ep0[s][3] = static_cast<uint8_t>(br.read(md.alpha_bits));
            ep1[s][3] = static_cast<uint8_t>(br.read(md.alpha_bits));
        }
    } else {
        for (int s = 0; s < md.subsets; s++) {
            ep0[s][3] = 255;
            ep1[s][3] = 255;
        }
    }

    uint8_t p0[3] = {0}, p1[3] = {0};
    if (md.endpoint_pbits) {
        for (int s = 0; s < md.subsets; s++) {
            p0[s] = static_cast<uint8_t>(br.read(1));
            p1[s] = static_cast<uint8_t>(br.read(1));
        }
    } else if (md.shared_pbits) {
        for (int s = 0; s < md.subsets; s++) {
            p0[s] = static_cast<uint8_t>(br.read(1));
            p1[s] = p0[s];
        }
    }

    for (int s = 0; s < md.subsets; s++) {
        int cbits = md.color_bits;
        int abits = md.alpha_bits;
        for (int c = 0; c < 3; c++) {
            if (md.endpoint_pbits || md.shared_pbits) {
                ep0[s][c] = unquantize(static_cast<uint8_t>((ep0[s][c] << 1) | p0[s]), static_cast<uint8_t>(cbits + 1));
                ep1[s][c] = unquantize(static_cast<uint8_t>((ep1[s][c] << 1) | p1[s]), static_cast<uint8_t>(cbits + 1));
            } else {
                ep0[s][c] = unquantize(ep0[s][c], static_cast<uint8_t>(cbits));
                ep1[s][c] = unquantize(ep1[s][c], static_cast<uint8_t>(cbits));
            }
        }
        if (abits > 0) {
            if (md.endpoint_pbits || md.shared_pbits) {
                ep0[s][3] = unquantize(static_cast<uint8_t>((ep0[s][3] << 1) | p0[s]), static_cast<uint8_t>(abits + 1));
                ep1[s][3] = unquantize(static_cast<uint8_t>((ep1[s][3] << 1) | p1[s]), static_cast<uint8_t>(abits + 1));
            } else {
                ep0[s][3] = unquantize(ep0[s][3], static_cast<uint8_t>(abits));
                ep1[s][3] = unquantize(ep1[s][3], static_cast<uint8_t>(abits));
            }
        }
    }

    uint8_t part16[16];
    int anchors[3];
    get_partition_and_anchors(mode, part_id, part16, anchors);

    uint8_t idx1[16] = {0}, idx2[16] = {0};
    for (int p = 0; p < 16; p++) {
        int s = part16[p];
        int bits = is_anchor(p, s, anchors) ? (md.index_bits - 1) : md.index_bits;
        idx1[p] = static_cast<uint8_t>(br.read(bits));
    }
    if (md.index2_bits > 0) {
        for (int p = 0; p < 16; p++) {
            int bits = (p == 0) ? (md.index2_bits - 1) : md.index2_bits;
            idx2[p] = static_cast<uint8_t>(br.read(bits));
        }
    }

    uint8_t tmp_rgba[64];
    for (int p = 0; p < 16; p++) {
        int s = part16[p];
        uint8_t ci = idx1[p];
        uint8_t ai = (md.index2_bits > 0) ? idx2[p] : idx1[p];
        int cbits = md.index_bits;
        int abits = (md.index2_bits > 0) ? md.index2_bits : md.index_bits;
        if (mode == 4 && idxsel == 1) {
            uint8_t t = ci; ci = ai; ai = t;
            int tb = cbits; cbits = abits; abits = tb;
        }
        const uint8_t* wtab_c = (cbits == 2) ? kWeights2 : (cbits == 3 ? kWeights3 : kWeights4);
        const uint8_t* wtab_a = (abits == 2) ? kWeights2 : (abits == 3 ? kWeights3 : kWeights4);
        uint8_t wc = wtab_c[ci];
        uint8_t wa = wtab_a[ai];

        tmp_rgba[p * 4 + 0] = interpolate_chan(ep0[s][0], ep1[s][0], wc);
        tmp_rgba[p * 4 + 1] = interpolate_chan(ep0[s][1], ep1[s][1], wc);
        tmp_rgba[p * 4 + 2] = interpolate_chan(ep0[s][2], ep1[s][2], wc);
        tmp_rgba[p * 4 + 3] = (md.alpha_bits > 0) ? interpolate_chan(ep0[s][3], ep1[s][3], wa) : 255;
    }

    if (rot != 0) {
        rotate_block_relaxed(tmp_rgba, out_rgba64, rot);
    } else {
        memcpy(out_rgba64, tmp_rgba, 64);
    }
}

BlockResult encode_block_all_modes(const uint8_t orig64[64], uint8_t out_block16[16]) {
    uint32_t best_ssd = 0xFFFFFFFFu;
    uint8_t best_mode = 6;
    uint8_t best_block[16] = {0};

    // Check if block is effectively opaque (alpha == 255 everywhere)
    bool has_varying_alpha = false;
    for (int p = 0; p < 16; p++) {
        if (orig64[p * 4 + 3] != 255) {
            has_varying_alpha = true;
            break;
        }
    }

    // Evaluate Modes 0, 1, 2, 3 (opaque RGB modes) and 6, 7 (RGBA modes)
    const int modes_to_try[6] = {6, 7, 1, 3, 0, 2};
    for (int mi = 0; mi < 6; mi++) {
        int m = modes_to_try[mi];
        const ModeDesc& md = kModes[m];
        if (has_varying_alpha && md.alpha_bits == 0) {
            // Still evaluate Mode 1/3 only if alpha loss is acceptable; decode_block handles exact alpha=255 penalty
        }

        uint8_t cand_parts[8] = {0};
        int n_cand = 1;
        if (md.partition_bits > 0) {
            n_cand = (m == 0) ? 4 : 6;
            pick_top_partitions(orig64, m, n_cand, cand_parts);
        }

        for (int ci = 0; ci < n_cand; ci++) {
            uint8_t pid = cand_parts[ci];
            uint8_t part16[16];
            int anchors[3];
            get_partition_and_anchors(m, pid, part16, anchors);

            uint8_t q_ep0[3][4] = {{0}}, q_ep1[3][4] = {{0}}, pbits[3][2] = {{0}};
            uint8_t idx16[16] = {0};
            for (int s = 0; s < md.subsets; s++) {
                refine_subset_endpoints(orig64, part16, static_cast<uint8_t>(s),
                                        md.color_bits, md.alpha_bits, md.alpha_bits > 0,
                                        md.endpoint_pbits != 0, md.shared_pbits != 0,
                                        anchors[s], md.index_bits,
                                        q_ep0[s], q_ep1[s], pbits[s], idx16);
            }

            uint8_t cand_block[16];
            uint8_t dec64[64];
            pack_mode_012367(m, pid, q_ep0, q_ep1, pbits, idx16, cand_block);
            decode_block(cand_block, dec64);
            uint32_t ssd = block_ssd_relaxed(orig64, dec64);
            if (ssd < best_ssd) {
                best_ssd = ssd;
                best_mode = static_cast<uint8_t>(m);
                memcpy(best_block, cand_block, 16);
            }
        }
    }

    // Evaluate Modes 4 & 5 (channel rotation + independent color/alpha indices)
    for (int m = 4; m <= 5; m++) {
        uint8_t cand_block[16];
        uint32_t ssd = 0;
        encode_mode_45(orig64, m, cand_block, ssd);
        if (ssd < best_ssd) {
            best_ssd = ssd;
            best_mode = static_cast<uint8_t>(m);
            memcpy(best_block, cand_block, 16);
        }
    }

    memcpy(out_block16, best_block, 16);
    return BlockResult{best_mode, best_ssd};
}

} // namespace bc7
