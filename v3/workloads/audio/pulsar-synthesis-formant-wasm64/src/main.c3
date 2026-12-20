module main;

import lut;
import pulsar;
import formant;

extern fn float sqrtf(float x) @cname("sqrtf");

const float SAMPLE_RATE = 48000.0f;
const usz BLOCK_LEN = 64;
const usz NUM_BLOCKS = 64;

fn ulong fnv1a_u64(ulong h, ulong v) @inline
{
    h ^= v;
    return h * 0x00000100000001b3UL;
}

fn int quantize_q24(float x) @inline
{
    float c = lut::clampf(x, -1.99f, 1.99f);
    return (int)(c * 8388608.0f);
}

fn bool run_kat(lut::LutBank* bank, ulong* hash_io)
{
    pulsar::PulsarVoice v;
    pulsar::init_voice(&v, SAMPLE_RATE);
    // 1. Silent-interval duty ratio KAT: f0 = 100 Hz (480 samples/period), f_formant = 400 Hz (duty = 0.25 -> 120 active samples)
    pulsar::set_params(&v, 100.0f, 400.0f);
    pulsar::set_masking(&v, 4, 0, 255);

    uint active_nonzero = 0;
    uint silent_nonzero = 0;
    for (usz i = 0; i < 480; i++)
    {
        float s = pulsar::step_raw(&v, bank);
        if (i < 120)
        {
            if (lut::fabsf_c3(s) > 1e-6f) active_nonzero++;
        }
        else if (i > 125 && i < 478)
        {
            if (lut::fabsf_c3(s) > 1e-7f) silent_nonzero++;
        }
    }
    if (active_nonzero < 100 || silent_nonzero != 0) return false;

    // 2. Burst masking KAT: burst_on=2, burst_off=2 over 4 periods (400 Hz fund = 120 samples/period)
    pulsar::init_voice(&v, SAMPLE_RATE);
    pulsar::set_params(&v, 400.0f, 1600.0f);
    pulsar::set_masking(&v, 2, 2, 255);
    for (usz i = 0; i < 480; i++)
    {
        (void)pulsar::step_raw(&v, bank);
    }
    if (v.pulses_masked == 0 || v.pulses_fired == 0) return false;

    // 3. Low-duty crest factor check: duty = 0.125 produces spiky pulse train
    pulsar::init_voice(&v, SAMPLE_RATE);
    pulsar::set_params(&v, 125.0f, 1000.0f);
    pulsar::set_masking(&v, 8, 0, 255);
    float sum_sq = 0.0f;
    float peak = 0.0f;
    for (usz i = 0; i < 384; i++)
    {
        float s = pulsar::step_raw(&v, bank);
        sum_sq += s * s;
        float a = lut::fabsf_c3(s);
        if (a > peak) peak = a;
    }
    // Check peak^2 / mean_sq > 4.0 (crest factor > 2.0) without needing sqrt
    float mean_sq = sum_sq / 384.0f;
    if (mean_sq <= 1e-9f || (peak * peak) < 4.0f * mean_sq) return false;

    ulong h = *hash_io;
    h = fnv1a_u64(h, (ulong)active_nonzero);
    h = fnv1a_u64(h, v.pulses_fired);
    h = fnv1a_u64(h, v.pulses_masked);
    h = fnv1a_u64(h, (ulong)(uint)quantize_q24(mean_sq));
    *hash_io = h;
    return true;
}

fn ulong benchmark() @export("benchmark")
{
    lut::LutBank bank;
    lut::init_lut_bank(&bank);

    ulong hash = 0xcbf29ce484222325UL;
    if (!run_kat(&bank, &hash))
    {
        return 0xDEAD_BEEF_CAFE_0004UL;
    }

    formant::FormantSynth synth;
    formant::init_synth(&synth, SAMPLE_RATE);

    float[BLOCK_LEN] block_buf;
    for (usz blk = 0; blk < NUM_BLOCKS; blk++)
    {
        float progress = (float)blk / (float)(NUM_BLOCKS - 1);

        // Fundamental sweeps from sub-audio pulsar rhythm (18 Hz) into pitched vocal tenor (260 Hz)
        float fund_hz = 18.0f + 242.0f * progress * progress;

        // Vowel trajectory sweeps /a/ -> /e/ -> /i/ -> /o/ -> /u/
        float vowel_pos = 4.0f * progress;

        // Apply Euclidean burst masking in middle section (blocks 20..44)
        if (blk == 20)
        {
            pulsar::set_masking(&synth.v1, 3, 1, 230);
            pulsar::set_masking(&synth.v2, 5, 2, 220);
            pulsar::set_masking(&synth.v3, 2, 1, 240);
        }
        else if (blk == 44)
        {
            pulsar::set_masking(&synth.v1, 4, 0, 255);
            pulsar::set_masking(&synth.v2, 4, 0, 255);
            pulsar::set_masking(&synth.v3, 4, 0, 255);
        }

        uint zcr = 0;
        float rms_sq = 0.0f;
        float peak = 0.0f;
        formant::render_block(&synth, &bank, fund_hz, vowel_pos, &block_buf[0], BLOCK_LEN, &zcr, &rms_sq, &peak);

        hash = fnv1a_u64(hash, (ulong)zcr);
        hash = fnv1a_u64(hash, (ulong)(uint)quantize_q24(rms_sq));
        hash = fnv1a_u64(hash, (ulong)(uint)quantize_q24(peak));
        for (usz i = 0; i < BLOCK_LEN; i++)
        {
            hash = fnv1a_u64(hash, (ulong)(uint)quantize_q24(block_buf[i]));
        }
    }

    hash = fnv1a_u64(hash, synth.v1.pulses_fired + synth.v2.pulses_fired + synth.v3.pulses_fired);
    hash = fnv1a_u64(hash, synth.v1.pulses_masked + synth.v2.pulses_masked + synth.v3.pulses_masked);
    return hash;
}
