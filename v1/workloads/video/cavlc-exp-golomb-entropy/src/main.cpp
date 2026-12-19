#include <stdint.h>
#include "glorp_shim.h"
#include "xxhash.h"
#include "cavlc.hpp"

using namespace cavlc;

namespace {

constexpr int MB_W = 20;
constexpr int MB_H = 12;
constexpr int FRAMES = 6;
constexpr int NUM_MBS = MB_W * MB_H;
constexpr size_t BITSTREAM_CAP = 512u * 1024u;

uint32_t xorshift32(uint32_t &s) {
    s ^= s << 13;
    s ^= s >> 17;
    s ^= s << 5;
    return s;
}

void synthesize_block(uint32_t &rng, int complexity_band, int16_t out[16]) {
    for (int i = 0; i < 16; i++) out[i] = 0;

    uint32_t r0 = xorshift32(rng);
    // Occasional skip / zero block
    if (complexity_band == 0 && (r0 & 3u) == 0u) return;

    int target_nz = 1 + static_cast<int>(r0 % (complexity_band == 0 ? 4u : (complexity_band == 1 ? 9u : 16u)));
    for (int k = 0; k < target_nz; k++) {
        uint32_t rk = xorshift32(rng);
        int pos = (k == 0) ? static_cast<int>(rk % 3u) : static_cast<int>((k * 16) / target_nz);
        if (pos > 15) pos = 15;
        int zig = ZIGZAG_4X4[pos];
        if (out[zig] != 0) continue;

        int sign = (rk & 0x100u) ? -1 : 1;
        int mag;
        if (pos >= target_nz / 2 || (rk & 7u) < 4u) {
            mag = 1; // realistic trailing ones
        } else if (pos < 2) {
            mag = 2 + static_cast<int>((rk >> 10) % 180u);
        } else {
            mag = 2 + static_cast<int>((rk >> 10) % 14u);
        }
        out[zig] = static_cast<int16_t>(sign * mag);
    }
}

} // namespace

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    CavlcTables *tables = static_cast<CavlcTables *>(glorp_malloc(sizeof(CavlcTables)));
    init_cavlc_tables(*tables);

    uint8_t *stream = static_cast<uint8_t *>(glorp_malloc(BITSTREAM_CAP));
    int16_t *src_blocks = static_cast<int16_t *>(glorp_malloc(static_cast<size_t>(NUM_MBS) * 16u * 16u * sizeof(int16_t)));
    int32_t *src_qp = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(NUM_MBS) * sizeof(int32_t)));
    uint32_t *src_cbp = static_cast<uint32_t *>(glorp_malloc(static_cast<size_t>(NUM_MBS) * sizeof(uint32_t)));

    NeighborTable enc_nb;
    NeighborTable dec_nb;
    enc_nb.init(MB_W, MB_H);
    dec_nb.init(MB_W, MB_H);

    XXH64_state_t *hash_state = XXH64_createState();
    XXH64_reset(hash_state, 0x9E3779B97F4A7C15ull);

    uint32_t rng = 0x13572468u;

    for (int frame = 0; frame < FRAMES; frame++) {
        // Reset neighbor counts for new IDR/P slice
        enc_nb.clear();
        dec_nb.clear();

        BitWriter bw;
        bw.init(stream, BITSTREAM_CAP);

        // Slice header via Exp-Golomb
        bw.write_ue(static_cast<uint32_t>(frame));
        bw.write_se((frame & 1) ? -3 : 2);

        for (int my = 0; my < MB_H; my++) {
            for (int mx = 0; mx < MB_W; mx++) {
                int mb_idx = my * MB_W + mx;
                int band = (mx + my + frame) % 3;

                int32_t qp_delta = static_cast<int32_t>((xorshift32(rng) % 11u)) - 5;
                src_qp[mb_idx] = qp_delta;

                uint32_t cbp_mask = 0;
                for (int b = 0; b < 16; b++) {
                    int16_t *blk = src_blocks + (static_cast<size_t>(mb_idx) * 16u + static_cast<size_t>(b)) * 16u;
                    synthesize_block(rng, band, blk);
                    uint8_t nz = 0;
                    for (int i = 0; i < 16; i++) {
                        if (blk[i] != 0) nz++;
                    }
                    if (nz > 0) cbp_mask |= (1u << b);
                }
                src_cbp[mb_idx] = cbp_mask;

                // Encode macroblock header + 16 4x4 residual blocks
                bw.write_se(qp_delta);
                bw.write_ue(cbp_mask);
                for (int b = 0; b < 16; b++) {
                    const int16_t *blk = src_blocks + (static_cast<size_t>(mb_idx) * 16u + static_cast<size_t>(b)) * 16u;
                    if ((cbp_mask & (1u << b)) == 0u) {
                        enc_nb.set_nz(mx, my, b, 0);
                        continue;
                    }
                    int nC = enc_nb.compute_nc(mx, my, b);
                    cavlc_encode_4x4(bw, blk, nC);
                    uint8_t nz = 0;
                    for (int i = 0; i < 16; i++) {
                        if (blk[i] != 0) nz++;
                    }
                    enc_nb.set_nz(mx, my, b, nz);
                }
            }
        }
        bw.flush();

        // Decode entire slice and verify bit-exact recovery
        BitReader br;
        br.init(stream, bw.byte_pos);

        uint32_t dec_frame = br.read_ue();
        int32_t dec_slice_qp = br.read_se();
        if (dec_frame != static_cast<uint32_t>(frame) || dec_slice_qp != ((frame & 1) ? -3 : 2)) {
            return 0xDEAD0001ull;
        }

        int16_t dec_blk[16];
        for (int my = 0; my < MB_H; my++) {
            for (int mx = 0; mx < MB_W; mx++) {
                int mb_idx = my * MB_W + mx;
                int32_t dec_qp = br.read_se();
                uint32_t dec_cbp = br.read_ue();
                if (dec_qp != src_qp[mb_idx] || dec_cbp != src_cbp[mb_idx]) {
                    return 0xDEAD0002ull | static_cast<uint64_t>(mb_idx);
                }

                for (int b = 0; b < 16; b++) {
                    const int16_t *orig = src_blocks + (static_cast<size_t>(mb_idx) * 16u + static_cast<size_t>(b)) * 16u;
                    if ((dec_cbp & (1u << b)) == 0u) {
                        dec_nb.set_nz(mx, my, b, 0);
                        for (int i = 0; i < 16; i++) {
                            if (orig[i] != 0) return 0xDEAD0003ull;
                        }
                        continue;
                    }
                    int nC = dec_nb.compute_nc(mx, my, b);
                    uint8_t dec_nz = 0;
                    if (!cavlc_decode_4x4(br, *tables, dec_blk, nC, dec_nz)) {
                        return 0xDEAD0004ull | (static_cast<uint64_t>(mb_idx) << 8) | static_cast<uint64_t>(b);
                    }
                    dec_nb.set_nz(mx, my, b, dec_nz);
                    for (int i = 0; i < 16; i++) {
                        if (dec_blk[i] != orig[i]) {
                            return 0xDEAD0005ull | (static_cast<uint64_t>(mb_idx) << 8) | static_cast<uint64_t>(b);
                        }
                    }
                    XXH64_update(hash_state, dec_blk, sizeof(dec_blk));
                }
            }
        }
        XXH64_update(hash_state, stream, bw.byte_pos);
    }

    return XXH64_digest(hash_state);
}
