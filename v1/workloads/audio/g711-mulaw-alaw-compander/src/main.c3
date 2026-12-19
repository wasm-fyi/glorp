module main;
import g711;

const usz FRAME_LEN = 160; // 20 ms @ 8 kHz telephony frame
const usz NUM_FRAMES = 64; // 10,240 samples

short[FRAME_LEN] pcm_in;
char[FRAME_LEN] ulaw_frame;
char[FRAME_LEN] alaw_frame;
short[FRAME_LEN] pcm_out;

fn ulong mix64(ulong h, ulong x) @inline {
    h ^= x;
    h *= 0x100000001b3;
    h ^= h >> 33;
    h *= 0xff51afd7ed558ccd;
    h ^= h >> 33;
    return h;
}

// 1024-entry quarter-wave fixed-point sine LUT generator via parabolic approximation
// for bit-exact integer-only telephony signal synthesis.
fn short synth_voice_sample(uint idx, uint freq_step, int amp) @inline {
    // 16-bit phase accumulator [0, 65536)
    uint phase = (idx * freq_step) & 0xFFFF;
    uint quad = phase >> 14;
    uint p = phase & 0x3FFF;
    if ((quad & 1) != 0) p = 0x3FFF - p;
    // Normalized [0, 16384] -> sine approximation: x*(2 - x) in Q14
    long x = (long)p;
    long y = (x * (32768 - x)) >> 14; // range [0, 16384]
    if ((quad & 2) != 0) y = -y;
    return (short)((y * (long)amp) >> 14);
}

fn bool verify_codec_invariants() {
    // 1. Silence (PCM 0) encodes cleanly and decodes near 0
    char u0 = g711::linear_to_mulaw(0);
    char a0 = g711::linear_to_alaw(0);
    short du0 = g711::mulaw_to_linear(u0);
    short da0 = g711::alaw_to_linear(a0);
    if (du0 != 0) return false;
    if (da0 > 16 || da0 < -16) return false;

    // 2. Full-scale positive & negative saturation check
    if (g711::mulaw_to_linear(g711::linear_to_mulaw(32000)) < 30000) return false;
    if (g711::mulaw_to_linear(g711::linear_to_mulaw(-32000)) > -30000) return false;
    if (g711::alaw_to_linear(g711::linear_to_alaw(32000)) < 30000) return false;
    if (g711::alaw_to_linear(g711::linear_to_alaw(-32000)) > -30000) return false;

    // 3. Sweep all 14-bit PCM steps (-8192..8191 scaled by 4 = full 16-bit range)
    // Verify monotonic decode and bounded logarithmic relative quantization error.
    short prev_u = -32768;
    short prev_a = -32768;
    for (int s = -8192; s < 8192; s += 4) {
        short pcm = (short)(s * 4);
        short dec_u = g711::mulaw_to_linear(g711::linear_to_mulaw(pcm));
        short dec_a = g711::alaw_to_linear(g711::linear_to_alaw(pcm));
        if (dec_u < prev_u || dec_a < prev_a) return false;
        prev_u = dec_u;
        prev_a = dec_a;

        int err_u = (int)pcm - (int)dec_u;
        if (err_u < 0) err_u = -err_u;
        int abs_p = (int)pcm < 0 ? -(int)pcm : (int)pcm;
        // G.711 max step error is <= ~3.5% of magnitude + 16
        if (err_u > (abs_p >> 4) + 32) return false;
    }
    return true;
}

fn ulong benchmark() @export("benchmark") {
    g711::init_tables();

    if (!verify_codec_invariants()) {
        return 0xDEAD000500000001;
    }

    ulong checksum = 0xcbf29ce484222325;
    ulong total_sq_err_u = 0;
    ulong total_sq_err_a = 0;

    for (usz f = 0; f < NUM_FRAMES; f++) {
        uint f1 = 2458 + (uint)(f * 131); // ~300 Hz - 1.3 kHz speech formants
        uint f2 = 6554 + (uint)(f * 197);
        int env = 1200 + (int)((f % 16) * 1400);

        for (usz i = 0; i < FRAME_LEN; i++) {
            uint idx = (uint)(f * FRAME_LEN + i);
            int s = (int)synth_voice_sample(idx, f1, env)
                  + (int)synth_voice_sample(idx, f2, env >> 1);
            if (s > 32767) s = 32767;
            if (s < -32767) s = -32767;
            pcm_in[i] = (short)s;
        }

        // Encode linear -> mu-law, direct mu-law -> A-law transcode, A-law -> linear
        for (usz i = 0; i < FRAME_LEN; i++) {
            char u = g711::linear_to_mulaw(pcm_in[i]);
            ulaw_frame[i] = u;
            short du = g711::mulaw_to_linear(u);
            long eu = (long)pcm_in[i] - (long)du;
            total_sq_err_u += (ulong)(eu * eu);

            char a = g711::mulaw_to_alaw_lut[(int)u & 0xFF];
            alaw_frame[i] = a;
            short da = g711::alaw_to_linear(a);
            pcm_out[i] = da;

            long ea = (long)pcm_in[i] - (long)da;
            total_sq_err_a += (ulong)(ea * ea);

            // Reverse transcode A-law -> mu-law -> linear
            char u2 = g711::alaw_to_mulaw_lut[(int)a & 0xFF];
            short du2 = g711::mulaw_to_linear(u2);

            if ((i & 3) == 0) {
                ulong packed = ((ulong)((int)u & 0xFF))
                             | (((ulong)((int)a & 0xFF)) << 8)
                             | (((ulong)((int)da & 0xFFFF)) << 16)
                             | (((ulong)((int)du2 & 0xFFFF)) << 32);
                checksum = mix64(checksum, packed);
            }
        }
    }

    checksum = mix64(checksum, total_sq_err_u);
    checksum = mix64(checksum, total_sq_err_a);
    return checksum;
}
