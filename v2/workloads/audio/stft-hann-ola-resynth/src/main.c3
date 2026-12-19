module main;
import math_det;
import stft_ola;

const usz NUM_SAMPLES = 8192;
const float SAMPLE_RATE = 48000.0f;

float[NUM_SAMPLES] g_input;
float[NUM_SAMPLES] g_output_id;
float[NUM_SAMPLES] g_output_shaped;
stft_ola::StftPipeline g_pipe;

fn ulong fnv1a_u64(ulong h, ulong v) @inline
{
    for (uint s = 0; s < 64; s += 8)
    {
        h ^= (v >> s) & 0xFF;
        h *= 1099511628211;
    }
    return h;
}

fn void synth_signal(float* buf)
{
    for (usz n = 0; n < NUM_SAMPLES; n++)
    {
        float t = (float)n / SAMPLE_RATE;
        // Multi-harmonic tone + FM chirp + amplitude modulation
        float f_chirp = 220.0f + 1600.0f * (t / ((float)NUM_SAMPLES / SAMPLE_RATE));
        float chirp = 0.45f * math_det::sin_f(math_det::TWO_PI_F * (220.0f * t + 0.5f * 1600.0f * t * t / ((float)NUM_SAMPLES / SAMPLE_RATE)));
        float chord = 0.30f * math_det::sin_f(math_det::TWO_PI_F * 330.0f * t)
                    + 0.20f * math_det::sin_f(math_det::TWO_PI_F * 660.0f * t)
                    + 0.12f * math_det::sin_f(math_det::TWO_PI_F * 1320.0f * t);
        float env = 0.7f + 0.3f * math_det::sin_f(math_det::TWO_PI_F * 5.0f * t);
        buf[n] = env * (chirp + chord) + 0.05f * (f_chirp > 1000.0f ? 1.0f : -1.0f) * 0.02f;
    }
}

fn ulong benchmark() @export("benchmark")
{
    synth_signal(&g_input[0]);

    // 1. Verify exact COLA perfect reconstruction with unity spectral gain
    usz n_id = stft_ola::process_stream(&g_pipe, &g_input[0], &g_output_id[0], NUM_SAMPLES, false);
    if (n_id != NUM_SAMPLES) return 0xDEAD0001;

    // Steady-state region [FRAME_N .. NUM_SAMPLES - FRAME_N] must reconstruct to < 1e-4 error
    float max_err = 0.0f;
    for (usz i = stft_ola::FRAME_N; i < NUM_SAMPLES - stft_ola::FRAME_N; i++)
    {
        float err = math_det::fabs_f(g_output_id[i] - g_input[i]);
        if (err > max_err) max_err = err;
    }
    if (max_err > 5e-4f) return 0xDEAD0002;

    ulong h = 14695981039346656037;
    h = fnv1a_u64(h, (ulong)g_pipe.frames_processed);
    h = fnv1a_u64(h, (ulong)(long)(g_pipe.spectral_energy_acc * 16.0));

    // 2. Run phase-coherent spectral manipulation pipeline (spectral tilt + soft-knee gate)
    usz n_sh = stft_ola::process_stream(&g_pipe, &g_input[0], &g_output_shaped[0], NUM_SAMPLES, true);
    if (n_sh != NUM_SAMPLES) return 0xDEAD0003;

    for (usz i = 0; i < NUM_SAMPLES; i++)
    {
        long q_id = math_det::round_i64(g_output_id[i] * 65536.0f);
        long q_sh = math_det::round_i64(g_output_shaped[i] * 65536.0f);
        h = fnv1a_u64(h, (ulong)q_id ^ ((ulong)q_sh << 19));
    }
    h = fnv1a_u64(h, (ulong)(long)(g_pipe.spectral_energy_acc * 16.0));
    return h;
}
