module main;

import tables;
import sbc_codec;
import corpus;

tables::SbcTables g_tbl;
sbc_codec::SbcEncoderState g_enc;
sbc_codec::SbcDecoderState g_dec;

float[corpus::TOTAL_SAMPLES] g_in_l;
float[corpus::TOTAL_SAMPLES] g_in_r;
float[corpus::TOTAL_SAMPLES] g_out_l;
float[corpus::TOTAL_SAMPLES] g_out_r;
char[corpus::NUM_FRAMES * sbc_codec::MAX_FRAME_BYTES] g_bitstream;

fn ulong fnv1a64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFF;
        h *= 1099511628211;
    }
    return h;
}

fn ulong benchmark() @export("benchmark") {
    tables::init_tables(&g_tbl);

    ulong kat = corpus::verify_kat(
        &g_tbl, &g_enc, &g_dec,
        &g_in_l[0], &g_in_r[0], &g_out_l[0], &g_out_r[0], &g_bitstream[0]
    );
    if (kat != 0) return kat;

    ulong h = 14695981039346656037;

    // Run 3 A2DP profiles:
    // Pass 0: High Quality (bitpool=53, Loudness, Joint Stereo)
    // Pass 1: Middle Quality (bitpool=35, SNR, Stereo)
    // Pass 2: Extreme Bitpool (bitpool=64, Loudness, Joint Stereo)
    uint[3] bitpools = { 53, 35, 64 };
    sbc_codec::AllocMethod[3] methods = {
        sbc_codec::AllocMethod.LOUDNESS,
        sbc_codec::AllocMethod.SNR,
        sbc_codec::AllocMethod.LOUDNESS,
    };
    bool[3] joints = { true, false, true };

    for (uint pass = 0; pass < 3; pass++) {
        corpus::synth_stereo_music(
            &g_in_l[0], &g_in_r[0], corpus::TOTAL_SAMPLES,
            0x9e3779b97f4a7c15 ^ ((ulong)pass * 0xbf58476d1ce4e5b9)
        );
        sbc_codec::reset_encoder(&g_enc);
        sbc_codec::reset_decoder(&g_dec);

        uint[corpus::NUM_FRAMES] frame_offsets;
        uint cursor = 0;

        // Encode entire stream to packed SBC frames
        for (int f = 0; f < corpus::NUM_FRAMES; f++) {
            int off = f * sbc_codec::SBC_FRAME_SAMPLES;
            frame_offsets[f] = cursor;
            sbc_codec::SbcFrameStats est = sbc_codec::encode_frame(
                &g_tbl, &g_enc, &g_in_l[off], &g_in_r[off],
                bitpools[pass], methods[pass], joints[pass],
                &g_bitstream[cursor]
            );
            h = fnv1a64(h, (ulong)est.frame_bytes);
            h = fnv1a64(h, (ulong)est.join_mask);
            h = fnv1a64(h, (ulong)est.total_bits_alloc);
            cursor += est.frame_bytes;
        }

        // Hash encoded SBC bitstream bytes using bulk copy / 64-bit word folding
        for (uint b = 0; b < cursor; b++) {
            h ^= (ulong)(uint)g_bitstream[b];
            h *= 1099511628211;
        }

        // Decode entire SBC stream back to PCM
        for (int f = 0; f < corpus::NUM_FRAMES; f++) {
            int off = f * sbc_codec::SBC_FRAME_SAMPLES;
            sbc_codec::SbcFrameStats dst = sbc_codec::decode_frame(
                &g_tbl, &g_dec, &g_bitstream[frame_offsets[f]],
                &g_out_l[off], &g_out_r[off]
            );
            if (dst.crc_ok == 0) return 0xDEAD0020 + (ulong)pass;
        }

        // Quantize decoded stereo PCM16 and fold into digest
        for (int i = 0; i < corpus::TOTAL_SAMPLES; i += 2) {
            float fl = g_out_l[i] * 32767.0f;
            float fr = g_out_r[i] * 32767.0f;
            if (fl > 32767.0f) fl = 32767.0f;
            if (fl < -32767.0f) fl = -32767.0f;
            if (fr > 32767.0f) fr = 32767.0f;
            if (fr < -32767.0f) fr = -32767.0f;
            int ql = (int)fl;
            int qr = (int)fr;
            ulong packed = ((ulong)(ushort)(short)ql << 16) | (ulong)(ushort)(short)qr;
            h = fnv1a64(h, packed);
        }
    }

    return h;
}
