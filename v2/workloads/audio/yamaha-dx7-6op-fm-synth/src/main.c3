module main;
import algos;
import dx7;
import math_det;

const usz BLOCK_SAMPLES = 1024;
const usz TOTAL_BLOCKS = 8;

dx7::VoiceBank4 g_voices;
float[BLOCK_SAMPLES] g_audio_block;

fn ulong fnv1a_u64(ulong h, ulong v) @inline
{
    for (uint s = 0; s < 64; s += 8)
    {
        h ^= (v >> s) & 0xFF;
        h *= 1099511628211;
    }
    return h;
}

fn dx7::Patch make_epiano_patch()
{
    dx7::Patch p;
    p.algo_idx = 4; // DX7 Algorithm 5 (0-indexed 4): 3 parallel 2-op stacks
    p.feedback_gain = 0.22f;
    p.lfo_rate_hz = 4.2f;
    p.lfo_pmd = 0.002f;

    // Pair A: OP2 -> OP1 (warm fundamental)
    p.ops[0] = { 1.0f,  0.0f, 0.88f, 0.65f, { 0.090f, 0.0018f, 0.0005f, 0.0025f }, { 1.00f, 0.72f, 0.45f, 0.0f } };
    p.ops[1] = { 1.0f,  0.3f, 0.42f, 0.85f, { 0.120f, 0.0045f, 0.0010f, 0.0040f }, { 1.00f, 0.38f, 0.15f, 0.0f } };
    // Pair B: OP4 -> OP3 (bell/tine harmonic)
    p.ops[2] = { 1.0f, -0.4f, 0.65f, 0.55f, { 0.100f, 0.0022f, 0.0006f, 0.0025f }, { 0.95f, 0.60f, 0.30f, 0.0f } };
    p.ops[3] = { 14.0f, 0.0f, 0.24f, 0.95f, { 0.250f, 0.0180f, 0.0060f, 0.0120f }, { 1.00f, 0.12f, 0.00f, 0.0f } };
    // Pair C: OP6(fb) -> OP5 (body fullness)
    p.ops[4] = { 1.0f,  0.5f, 0.55f, 0.45f, { 0.080f, 0.0015f, 0.0004f, 0.0020f }, { 0.90f, 0.65f, 0.40f, 0.0f } };
    p.ops[5] = { 2.0f,  0.0f, 0.30f, 0.75f, { 0.140f, 0.0050f, 0.0012f, 0.0050f }, { 0.95f, 0.30f, 0.08f, 0.0f } };
    return p;
}

fn dx7::Patch make_fm_brass_patch()
{
    dx7::Patch p;
    p.algo_idx = 17; // DX7 Algorithm 18 (0-indexed 17): multi-modulator stack into OP1
    p.feedback_gain = 0.38f;
    p.lfo_rate_hz = 5.5f;
    p.lfo_pmd = 0.004f;

    p.ops[0] = { 1.0f,  0.0f, 0.92f, 0.70f, { 0.012f, 0.0030f, 0.0002f, 0.0035f }, { 1.00f, 0.85f, 0.80f, 0.0f } };
    p.ops[1] = { 1.0f,  0.6f, 0.48f, 0.80f, { 0.008f, 0.0025f, 0.0003f, 0.0040f }, { 1.00f, 0.78f, 0.70f, 0.0f } };
    p.ops[2] = { 2.0f, -0.5f, 0.36f, 0.85f, { 0.006f, 0.0020f, 0.0004f, 0.0050f }, { 1.00f, 0.65f, 0.50f, 0.0f } };
    p.ops[3] = { 1.0f,  0.2f, 0.55f, 0.60f, { 0.010f, 0.0028f, 0.0003f, 0.0040f }, { 0.95f, 0.70f, 0.60f, 0.0f } };
    p.ops[4] = { 3.0f,  0.0f, 0.28f, 0.90f, { 0.015f, 0.0045f, 0.0008f, 0.0060f }, { 1.00f, 0.45f, 0.30f, 0.0f } };
    p.ops[5] = { 1.0f, -0.3f, 0.40f, 0.75f, { 0.020f, 0.0050f, 0.0010f, 0.0070f }, { 0.90f, 0.50f, 0.35f, 0.0f } };
    return p;
}

fn dx7::Patch make_bell_patch()
{
    dx7::Patch p;
    p.algo_idx = 6; // DX7 Algorithm 7 (0-indexed 6): [(6->5 + 4)->3], [2->1]
    p.feedback_gain = 0.28f;
    p.lfo_rate_hz = 2.1f;
    p.lfo_pmd = 0.001f;

    p.ops[0] = { 1.000f,  0.0f, 0.85f, 0.75f, { 0.200f, 0.0008f, 0.0002f, 0.0010f }, { 1.00f, 0.50f, 0.20f, 0.0f } };
    p.ops[1] = { 2.756f,  0.0f, 0.52f, 0.90f, { 0.250f, 0.0015f, 0.0004f, 0.0015f }, { 1.00f, 0.35f, 0.10f, 0.0f } };
    p.ops[2] = { 1.000f,  0.8f, 0.68f, 0.65f, { 0.180f, 0.0010f, 0.0003f, 0.0012f }, { 0.95f, 0.45f, 0.15f, 0.0f } };
    p.ops[3] = { 5.404f,  0.0f, 0.38f, 0.95f, { 0.300f, 0.0030f, 0.0008f, 0.0025f }, { 1.00f, 0.20f, 0.05f, 0.0f } };
    p.ops[4] = { 3.500f, -0.5f, 0.44f, 0.85f, { 0.220f, 0.0020f, 0.0005f, 0.0020f }, { 0.90f, 0.30f, 0.08f, 0.0f } };
    p.ops[5] = { 1.000f,  0.0f, 0.32f, 0.80f, { 0.150f, 0.0025f, 0.0006f, 0.0020f }, { 0.95f, 0.25f, 0.06f, 0.0f } };
    return p;
}

fn ulong benchmark() @export("benchmark")
{
    ulong h = 14695981039346656037;

    dx7::Patch[3] patches = {
        make_epiano_patch(),
        make_fm_brass_patch(),
        make_bell_patch()
    };

    uint[4][3] chords = {
        { 60, 64, 67, 71 }, // Cmaj7
        { 53, 57, 60, 64 }, // Fmaj7
        { 55, 59, 62, 65 }, // G7
    };

    for (usz p_idx = 0; p_idx < 3; p_idx++)
    {
        dx7::reset_voices(&g_voices);
        dx7::Patch patch = patches[p_idx];

        // Trigger 4-voice chord with staggered velocities
        for (usz v = 0; v < 4; v++)
        {
            dx7::trigger_note(&g_voices, &patch, v, chords[p_idx][v], 0.72f + 0.08f * (float)v);
        }

        double energy = 0.0;
        float peak = 0.0f;
        for (usz blk = 0; blk < TOTAL_BLOCKS; blk++)
        {
            // Release all 4 voices at block 5 to exercise EG stage 3 release tail
            if (blk == 5)
            {
                for (usz v = 0; v < 4; v++) dx7::release_note(&g_voices, v);
            }
            dx7::render_block(&g_voices, &patch, &g_audio_block[0], BLOCK_SAMPLES);

            for (usz i = 0; i < BLOCK_SAMPLES; i++)
            {
                float s = g_audio_block[i];
                float as = math_det::fabs_f(s);
                if (as > peak) peak = as;
                energy += (double)(s * s);
                long q = math_det::round_i64(s * 65536.0f);
                h = fnv1a_u64(h, (ulong)q);
            }
        }

        // Verify audio was synthesized cleanly within bounded range
        if (peak < 0.05f || peak > 6.0f || energy < 1.0)
        {
            return 0xDEAD0000 ^ (ulong)p_idx;
        }
        h = fnv1a_u64(h, (ulong)math_det::round_i64(peak * 65536.0f));
    }

    return h;
}
