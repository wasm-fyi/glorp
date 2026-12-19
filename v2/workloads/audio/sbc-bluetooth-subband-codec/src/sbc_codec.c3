module sbc_codec;

import tables;

const int SBC_SUBBANDS = 8;
const int SBC_BLOCKS = 16;
const int SBC_CHANNELS = 2;
const int SBC_FRAME_SAMPLES = SBC_BLOCKS * SBC_SUBBANDS; // 128 samples/channel/frame
const int MAX_FRAME_BYTES = 256;

enum AllocMethod : int {
    LOUDNESS,
    SNR,
}

struct SbcFrameStats {
    uint frame_bytes;
    uint bitpool;
    uint crc_ok;
    uint join_mask;
    uint total_bits_alloc;
}

struct SbcEncoderState {
    float[80][2] x; // 80-tap sliding analysis delay line per channel
}

struct SbcDecoderState {
    float[160][2] v; // 160-tap sliding synthesis delay line per channel
}

fn void reset_encoder(SbcEncoderState* st) {
    for (int ch = 0; ch < 2; ch++) {
        for (int i = 0; i < 80; i++) st.x[ch][i] = 0.0f;
    }
}

fn void reset_decoder(SbcDecoderState* st) {
    for (int ch = 0; ch < 2; ch++) {
        for (int i = 0; i < 160; i++) st.v[ch][i] = 0.0f;
    }
}

fn float abs_f(float x) {
    return x < 0.0f ? -x : x;
}

// Polyphase 8-subband analysis for 1 block (8 PCM samples) -> 8 subband samples
fn void analyze_block(tables::SbcTables* tbl, SbcEncoderState* st, int ch, float* pcm8, float* sb8) {
    // Shift X[0..71] -> X[8..79]
    for (int i = 79; i >= 8; i--) {
        st.x[ch][i] = st.x[ch][i - 8];
    }
    for (int j = 0; j < 8; j++) {
        st.x[ch][7 - j] = pcm8[j];
    }

    float[16] y;
    for (int k = 0; k < 16; k++) {
        float acc = 0.0f;
        for (int j = 0; j < 5; j++) {
            int idx = k + 16 * j;
            acc += tbl.proto_ana[idx] * st.x[ch][idx];
        }
        y[k] = acc;
    }

    for (int i = 0; i < 8; i++) {
        float sum = 0.0f;
        for (int k = 0; k < 16; k++) {
            sum += tbl.cos_ana[i][k] * y[k];
        }
        sb8[i] = sum;
    }
}

// Polyphase 8-subband synthesis for 8 subband samples -> 8 PCM samples
fn void synthesize_block(tables::SbcTables* tbl, SbcDecoderState* st, int ch, float* sb8, float* pcm8) {
    for (int i = 159; i >= 16; i--) {
        st.v[ch][i] = st.v[ch][i - 16];
    }
    for (int k = 0; k < 16; k++) {
        float sum = 0.0f;
        for (int i = 0; i < 8; i++) {
            sum += tbl.cos_syn[k][i] * sb8[i];
        }
        st.v[ch][k] = sum;
    }

    float[80] u;
    for (int i = 0; i < 5; i++) {
        for (int j = 0; j < 8; j++) {
            u[i * 16 + j] = st.v[ch][i * 32 + j];
            u[i * 16 + 8 + j] = st.v[ch][i * 32 + 24 + j];
        }
    }

    for (int j = 0; j < 8; j++) {
        float sum = 0.0f;
        for (int i = 0; i < 10; i++) {
            int idx = j + 8 * i;
            sum += u[idx] * tbl.proto_syn[idx];
        }
        pcm8[j] = sum;
    }
}

// A2DP Section 12.6.3 bit allocation for stereo/joint-stereo 8 subbands
fn uint compute_bit_allocation(int[8][2]* sf, uint bitpool, AllocMethod method, int[8][2]* bits_out) {
    int[8][2] bitneed;
    int max_bitneed = 0;

    for (int ch = 0; ch < 2; ch++) {
        for (int sb = 0; sb < 8; sb++) {
            int s = (*sf)[ch][sb];
            int bn;
            if (method == AllocMethod.SNR) {
                bn = s;
            } else {
                if (s == 0) {
                    bn = -5;
                } else {
                    int loudness = s - tables::SBC_OFFSET_8_44K[sb];
                    bn = (loudness > 0) ? (loudness / 2) : loudness;
                }
            }
            bitneed[ch][sb] = bn;
            if (bn > max_bitneed) max_bitneed = bn;
        }
    }

    int bitcount = 0;
    int slicecount = 0;
    int bitslice = max_bitneed + 1;

    while (true) {
        bitslice--;
        bitcount += slicecount;
        slicecount = 0;
        for (int ch = 0; ch < 2; ch++) {
            for (int sb = 0; sb < 8; sb++) {
                if (bitneed[ch][sb] > bitslice + 1 && bitneed[ch][sb] < bitslice + 16) {
                    slicecount++;
                } else if (bitneed[ch][sb] == bitslice + 1) {
                    slicecount += 2;
                }
            }
        }
        if (bitcount + slicecount >= (int)bitpool || bitslice < -16) {
            break;
        }
    }

    if (bitcount + slicecount == (int)bitpool) {
        bitcount += slicecount;
        bitslice--;
    }

    for (int ch = 0; ch < 2; ch++) {
        for (int sb = 0; sb < 8; sb++) {
            if (bitneed[ch][sb] < bitslice + 2) {
                (*bits_out)[ch][sb] = 0;
            } else {
                int b = bitneed[ch][sb] - bitslice;
                if (b > 16) b = 16;
                (*bits_out)[ch][sb] = b;
            }
        }
    }

    // Distribute remaining bits across subbands
    int ch = 0;
    int sb = 0;
    while (bitcount < (int)bitpool && sb < 8) {
        if ((*bits_out)[ch][sb] >= 2 && (*bits_out)[ch][sb] < 16) {
            (*bits_out)[ch][sb]++;
            bitcount++;
        } else if (bitneed[ch][sb] == bitslice + 1 && (int)bitpool > bitcount + 1) {
            (*bits_out)[ch][sb] = 2;
            bitcount += 2;
        }
        ch++;
        if (ch == 2) {
            ch = 0;
            sb++;
        }
    }

    ch = 0;
    sb = 0;
    while (bitcount < (int)bitpool && sb < 8) {
        if ((*bits_out)[ch][sb] < 16) {
            (*bits_out)[ch][sb]++;
            bitcount++;
        }
        ch++;
        if (ch == 2) {
            ch = 0;
            sb++;
        }
    }

    return (uint)bitcount;
}

struct BitWriter {
    char* buf;
    uint bit_pos;
}

fn void bw_put(BitWriter* bw, uint val, int nbits) {
    for (int i = nbits - 1; i >= 0; i--) {
        uint bit = (val >> i) & 1;
        uint byte_idx = bw.bit_pos >> 3;
        uint shift = 7 - (bw.bit_pos & 7);
        if (bit != 0) {
            bw.buf[byte_idx] = (char)((uint)bw.buf[byte_idx] | (1u << shift));
        }
        bw.bit_pos++;
    }
}

struct BitReader {
    char* buf;
    uint bit_pos;
}

fn uint br_get(BitReader* br, int nbits) {
    uint val = 0;
    for (int i = 0; i < nbits; i++) {
        uint byte_idx = br.bit_pos >> 3;
        uint shift = 7 - (br.bit_pos & 7);
        uint bit = ((uint)br.buf[byte_idx] >> shift) & 1u;
        val = (val << 1) | bit;
        br.bit_pos++;
    }
    return val;
}

fn char compute_sbc_crc(tables::SbcTables* tbl, char* frame, uint header_bytes, uint scale_bits) {
    uint crc = 0x0F;
    // CRC covers bytes 1 and 2 (ignoring syncword at 0 and crc byte at 3)
    crc = (uint)tbl.crc_table[crc ^ (uint)frame[1]];
    crc = (uint)tbl.crc_table[crc ^ (uint)frame[2]];
    uint full_bytes = scale_bits >> 3;
    uint rem_bits = scale_bits & 7;
    for (uint i = 0; i < full_bytes; i++) {
        crc = (uint)tbl.crc_table[crc ^ (uint)frame[header_bytes + i]];
    }
    if (rem_bits > 0) {
        uint octet = (uint)frame[header_bytes + full_bytes];
        for (uint b = 0; b < rem_bits; b++) {
            uint bit = (octet >> (7 - b)) & 1;
            uint msb = (crc >> 7) & 1;
            crc = ((crc << 1) & 0xFF);
            if ((bit ^ msb) != 0) crc ^= 0x1D;
        }
    }
    return (char)crc;
}

// Encode one 128-sample stereo frame -> bitstream, returning SbcFrameStats (multi-value!)
fn SbcFrameStats encode_frame(
    tables::SbcTables* tbl,
    SbcEncoderState* enc,
    float* pcm_l,
    float* pcm_r,
    uint bitpool,
    AllocMethod method,
    bool joint_stereo,
    char* out_frame
) {
    float[8][16][2] sb_samples;
    for (int blk = 0; blk < SBC_BLOCKS; blk++) {
        analyze_block(tbl, enc, 0, &pcm_l[blk * 8], &sb_samples[0][blk][0]);
        analyze_block(tbl, enc, 1, &pcm_r[blk * 8], &sb_samples[1][blk][0]);
    }

    // Joint-stereo mid/side decision per subband 0..6 (subband 7 never joined per A2DP spec)
    uint join_mask = 0;
    if (joint_stereo) {
        for (int sb = 0; sb < 7; sb++) {
            float max_lr = 0.0f;
            float max_ms = 0.0f;
            for (int blk = 0; blk < SBC_BLOCKS; blk++) {
                float l = sb_samples[0][blk][sb];
                float r = sb_samples[1][blk][sb];
                float al = abs_f(l);
                float ar = abs_f(r);
                if (al > max_lr) max_lr = al;
                if (ar > max_lr) max_lr = ar;
                float m = 0.5f * (l + r);
                float s = 0.5f * (l - r);
                float am = abs_f(m);
                float as_ = abs_f(s);
                if (am > max_ms) max_ms = am;
                if (as_ > max_ms) max_ms = as_;
            }
            if (max_ms < max_lr * 0.92f) {
                join_mask |= (1u << (7 - sb));
                for (int blk = 0; blk < SBC_BLOCKS; blk++) {
                    float l = sb_samples[0][blk][sb];
                    float r = sb_samples[1][blk][sb];
                    sb_samples[0][blk][sb] = 0.5f * (l + r);
                    sb_samples[1][blk][sb] = 0.5f * (l - r);
                }
            }
        }
    }

    // Compute scale factors sf[ch][sb] in 0..15 (2^(sf+1) scale)
    int[8][2] sf;
    for (int ch = 0; ch < 2; ch++) {
        for (int sb = 0; sb < 8; sb++) {
            float peak = 0.0f;
            for (int blk = 0; blk < SBC_BLOCKS; blk++) {
                float a = abs_f(sb_samples[ch][blk][sb]);
                if (a > peak) peak = a;
            }
            int s = 0;
            float thresh = 2.0f / 32768.0f;
            while (s < 15 && peak > thresh) {
                thresh *= 2.0f;
                s++;
            }
            sf[ch][sb] = s;
        }
    }

    int[8][2] bits;
    uint used_bits = compute_bit_allocation(&sf, bitpool, method, &bits);

    for (int i = 0; i < MAX_FRAME_BYTES; i++) out_frame[i] = 0;
    BitWriter bw = { out_frame, 0 };

    // A2DP 4-byte SBC header: Syncword 0x9C, config byte (44.1kHz=2, 16blk=3, JS=3 or Stereo=2, SNR/Loudness, 8sb=1), bitpool, CRC placeholder
    bw_put(&bw, 0x9C, 8);
    uint chan_mode = joint_stereo ? 3u : 2u;
    uint alloc_bit = (method == AllocMethod.SNR) ? 1u : 0u;
    uint cfg = (2u << 6) | (3u << 4) | (chan_mode << 2) | (alloc_bit << 1) | 1u;
    bw_put(&bw, cfg, 8);
    bw_put(&bw, bitpool, 8);
    bw_put(&bw, 0, 8); // CRC placeholder

    if (joint_stereo) {
        bw_put(&bw, join_mask, 8);
    }

    for (int ch = 0; ch < 2; ch++) {
        for (int sb = 0; sb < 8; sb++) {
            bw_put(&bw, (uint)sf[ch][sb], 4);
        }
    }

    // Mid-range uniform quantization of subband samples
    for (int blk = 0; blk < SBC_BLOCKS; blk++) {
        for (int ch = 0; ch < 2; ch++) {
            for (int sb = 0; sb < 8; sb++) {
                int b = bits[ch][sb];
                if (b > 0) {
                    float scale = 1.0f;
                    int s = sf[ch][sb];
                    for (int k = 0; k <= s; k++) scale *= 2.0f;
                    scale *= (1.0f / 32768.0f);
                    float levels_half = (float)((1u << (b - 1)) - 1u);
                    float norm = sb_samples[ch][blk][sb] / scale;
                    if (norm > 1.0f) norm = 1.0f;
                    if (norm < -1.0f) norm = -1.0f;
                    int q = (int)((norm + 1.0f) * levels_half + 0.5f);
                    uint max_q = (1u << b) - 1u;
                    if (q < 0) q = 0;
                    if ((uint)q > max_q) q = (int)max_q;
                    bw_put(&bw, (uint)q, b);
                }
            }
        }
    }

    while ((bw.bit_pos & 7) != 0) bw_put(&bw, 0, 1);

    uint scale_bits = (joint_stereo ? 8u : 0u) + 64u;
    out_frame[3] = compute_sbc_crc(tbl, out_frame, 4, scale_bits);

    return (SbcFrameStats) { bw.bit_pos >> 3, bitpool, 1, join_mask, used_bits };
}

// Decode one SBC frame back to 128 stereo PCM samples
fn SbcFrameStats decode_frame(
    tables::SbcTables* tbl,
    SbcDecoderState* dec,
    char* in_frame,
    float* pcm_l,
    float* pcm_r
) {
    BitReader br = { in_frame, 0 };
    uint sync = br_get(&br, 8);
    uint cfg = br_get(&br, 8);
    uint bitpool = br_get(&br, 8);
    uint rx_crc = br_get(&br, 8);

    if (sync != 0x9C) {
        return (SbcFrameStats) { 0, bitpool, 0, 0, 0 };
    }

    uint chan_mode = (cfg >> 2) & 3u;
    bool joint_stereo = (chan_mode == 3u);
    AllocMethod method = ((cfg >> 1) & 1u) != 0 ? AllocMethod.SNR : AllocMethod.LOUDNESS;

    uint scale_bits = (joint_stereo ? 8u : 0u) + 64u;
    char calc_crc = compute_sbc_crc(tbl, in_frame, 4, scale_bits);
    uint crc_ok = ((uint)calc_crc == rx_crc) ? 1u : 0u;

    uint join_mask = 0;
    if (joint_stereo) {
        join_mask = br_get(&br, 8);
    }

    int[8][2] sf;
    for (int ch = 0; ch < 2; ch++) {
        for (int sb = 0; sb < 8; sb++) {
            sf[ch][sb] = (int)br_get(&br, 4);
        }
    }

    int[8][2] bits;
    uint used_bits = compute_bit_allocation(&sf, bitpool, method, &bits);

    float[8][16][2] sb_samples;
    for (int blk = 0; blk < SBC_BLOCKS; blk++) {
        for (int ch = 0; ch < 2; ch++) {
            for (int sb = 0; sb < 8; sb++) {
                int b = bits[ch][sb];
                if (b > 0) {
                    uint q = br_get(&br, b);
                    float scale = 1.0f;
                    int s = sf[ch][sb];
                    for (int k = 0; k <= s; k++) scale *= 2.0f;
                    scale *= (1.0f / 32768.0f);
                    float levels_half = (float)((1u << (b - 1)) - 1u);
                    float norm = ((float)q / levels_half) - 1.0f;
                    sb_samples[ch][blk][sb] = norm * scale;
                } else {
                    sb_samples[ch][blk][sb] = 0.0f;
                }
            }
        }
    }

    if (joint_stereo) {
        for (int sb = 0; sb < 7; sb++) {
            if ((join_mask & (1u << (7 - sb))) != 0) {
                for (int blk = 0; blk < SBC_BLOCKS; blk++) {
                    float m = sb_samples[0][blk][sb];
                    float s = sb_samples[1][blk][sb];
                    sb_samples[0][blk][sb] = m + s;
                    sb_samples[1][blk][sb] = m - s;
                }
            }
        }
    }

    for (int blk = 0; blk < SBC_BLOCKS; blk++) {
        synthesize_block(tbl, dec, 0, &sb_samples[0][blk][0], &pcm_l[blk * 8]);
        synthesize_block(tbl, dec, 1, &sb_samples[1][blk][0], &pcm_r[blk * 8]);
    }

    while ((br.bit_pos & 7) != 0) br_get(&br, 1);
    return (SbcFrameStats) { br.bit_pos >> 3, bitpool, crc_ok, join_mask, used_bits };
}
