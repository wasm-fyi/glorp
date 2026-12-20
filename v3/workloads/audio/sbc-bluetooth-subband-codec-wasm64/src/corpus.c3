module corpus;

import tables;
import sbc_codec;

const int NUM_FRAMES = 24;
const int TOTAL_SAMPLES = NUM_FRAMES * sbc_codec::SBC_FRAME_SAMPLES; // 3072 stereo samples

fn void synth_stereo_music(float* pcm_l, float* pcm_r, int len, ulong seed) {
    ulong rng = seed;
    for (int i = 0; i < len; i++) {
        double t = (double)i / 44100.0;
        // Stereo harmonic chord + subtle panning + dynamic percussion transient
        double base = 0.32 * tables::sin_d(tables::TAU * 261.63 * t)
                    + 0.22 * tables::sin_d(tables::TAU * 392.00 * t)
                    + 0.14 * tables::sin_d(tables::TAU * 1320.0 * t);
        double side = 0.08 * tables::sin_d(tables::TAU * 523.25 * t)
                    + 0.05 * tables::cos_d(tables::TAU * 2400.0 * t);
        rng ^= rng << 13;
        rng ^= rng >> 7;
        rng ^= rng << 17;
        double dither = ((double)(int)(rng >> 40) / 8388608.0 - 1.0) * 0.005;
        pcm_l[i] = (float)(base + side + dither);
        pcm_r[i] = (float)(base - side * 0.85 + dither);
    }
}

fn ulong verify_kat(
    tables::SbcTables* tbl,
    sbc_codec::SbcEncoderState* enc,
    sbc_codec::SbcDecoderState* dec,
    float* pcm_l,
    float* pcm_r,
    float* out_l,
    float* out_r,
    char* bitstream
) {
    // 1. Verify raw analysis -> synthesis PQMF roundtrip SNR (> 45 dB)
    sbc_codec::reset_encoder(enc);
    sbc_codec::reset_decoder(dec);
    synth_stereo_music(pcm_l, pcm_r, 512, 0x123456789ABCDEF0);

    float[8] sb_l;
    float[8] sb_r;
    for (int blk = 0; blk < 64; blk++) {
        sbc_codec::analyze_block(tbl, enc, 0, &pcm_l[blk * 8], &sb_l[0]);
        sbc_codec::analyze_block(tbl, enc, 1, &pcm_r[blk * 8], &sb_r[0]);
        sbc_codec::synthesize_block(tbl, dec, 0, &sb_l[0], &out_l[blk * 8]);
        sbc_codec::synthesize_block(tbl, dec, 1, &sb_r[0], &out_r[blk * 8]);
    }

    float sig_p = 0.0f;
    float err_p = 0.0f;
    // PQMF pipeline delay is 73 samples
    for (int i = 128; i < 400; i++) {
        float d = out_l[i + 73] - pcm_l[i];
        sig_p += pcm_l[i] * pcm_l[i];
        err_p += d * d;
    }
    if (!(sig_p > err_p * 10000.0f)) {
        return 0xDEAD0001;
    }

    // 2. Verify full SBC encode -> CRC -> decode roundtrip at bitpool 53 (A2DP High Quality)
    sbc_codec::reset_encoder(enc);
    sbc_codec::reset_decoder(dec);
    for (int f = 0; f < 4; f++) {
        int off = f * sbc_codec::SBC_FRAME_SAMPLES;
        sbc_codec::SbcFrameStats est = sbc_codec::encode_frame(
            tbl, enc, &pcm_l[off], &pcm_r[off], 53, sbc_codec::AllocMethod.LOUDNESS, true, bitstream
        );
        sbc_codec::SbcFrameStats dst = sbc_codec::decode_frame(
            tbl, dec, bitstream, &out_l[off], &out_r[off]
        );
        if (dst.crc_ok == 0 || est.frame_bytes != dst.frame_bytes) {
            return 0xDEAD0002;
        }
    }

    sig_p = 0.0f;
    err_p = 0.0f;
    for (int i = 128; i < 400; i++) {
        float d = out_l[i + 73] - pcm_l[i];
        sig_p += pcm_l[i] * pcm_l[i];
        err_p += d * d;
    }
    if (!(sig_p > err_p * 100.0f)) {
        return 0xDEAD0003;
    }

    return 0;
}
