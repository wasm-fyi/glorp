module main;
import r128;

const int BLOCK_FLOAT_LEN = r128::HOP_SAMPLES * r128::CHANNELS;
const int NUM_100MS_BLOCKS = 36; // 3.6 seconds of 5.0 surround broadcast audio

R128Meter g_meter;
float[BLOCK_FLOAT_LEN] g_block_pcm;

fn double cos_pure(double x)
{
    const double PI = 3.14159265358979323846;
    const double TWO_PI = 6.28318530717958647692;
    const double INV_TWO_PI = 0.15915494309189533577;
    long turns = (long)(x * INV_TWO_PI);
    x -= (double)turns * TWO_PI;
    if (x > PI) x -= TWO_PI;
    if (x < -PI) x += TWO_PI;
    double sign = 1.0;
    if (x > PI * 0.5) { x = PI - x; sign = -1.0; }
    else if (x < -PI * 0.5) { x = -PI - x; sign = -1.0; }
    double x2 = x * x;
    return sign * (1.0 + x2 * (-0.5 + x2 * (0.041666667 + x2 * (-0.0013888889 + x2 * 0.000024801587))));
}

fn double sin_pure(double x) @inline
{
    return cos_pure(x - 1.5707963267948966);
}

alias EnvShapeFn = fn float(int blk, int n);

fn float env_dialogue(int blk, int n)
{
    // Dynamic broadcast speech envelope with quiet pause at blocks 10..13 (tested by gating!)
    if (blk >= 10 && blk <= 13) return 0.0008f;
    if (blk >= 22 && blk <= 29) return 0.42f;
    return 0.18f;
}

fn float env_surround_ambience(int blk, int n)
{
    float base = (blk >= 20) ? 0.25f : 0.09f;
    return base * (0.8f + 0.2f * (float)sin_pure((double)n * 0.002));
}

fn void synthesize_surround_block(int blk, EnvShapeFn fg_fn, EnvShapeFn bg_fn)
{
    const double TWO_PI = 6.28318530717958647692;
    const double SR = 48000.0;
    int offset = blk * r128::HOP_SAMPLES;

    for (int n = 0; n < r128::HOP_SAMPLES; n++)
    {
        double t = (double)(offset + n) / SR;
        float fg = fg_fn(blk, n);
        float bg = bg_fn(blk, n);

        float c = fg * (float)(0.65 * sin_pure(TWO_PI * 240.0 * t) + 0.35 * sin_pure(TWO_PI * 980.0 * t));
        float l = bg * (float)sin_pure(TWO_PI * 440.0 * t) + 0.45f * c;
        float r = bg * (float)cos_pure(TWO_PI * 443.0 * t) + 0.45f * c;
        float ls = bg * 0.75f * (float)sin_pure(TWO_PI * 1850.0 * t + 0.5);
        float rs = bg * 0.75f * (float)cos_pure(TWO_PI * 1860.0 * t - 0.5);

        int idx = n * r128::CHANNELS;
        g_block_pcm[idx + 0] = l;
        g_block_pcm[idx + 1] = r;
        g_block_pcm[idx + 2] = c;
        g_block_pcm[idx + 3] = ls;
        g_block_pcm[idx + 4] = rs;
    }
}

fn ulong fnv1a64_i64(ulong h, long v) @inline
{
    h ^= (ulong)v;
    return h * 1099511628211;
}

fn ulong benchmark() @export("benchmark")
{
    r128::meter_init(&g_meter);
    EnvShapeFn fg = &env_dialogue;
    EnvShapeFn bg = &env_surround_ambience;

    ulong h = 14695981039346656037;

    for (int blk = 0; blk < NUM_100MS_BLOCKS; blk++)
    {
        synthesize_surround_block(blk, fg, bg);
        LufsPair pair = r128::process_100ms_block(&g_meter, &g_block_pcm[0]);
        long q_mom = (long)(pair.momentary * 1000.0);
        long q_st  = (long)(pair.short_term * 1000.0);
        h = fnv1a64_i64(h, q_mom);
        h = fnv1a64_i64(h, q_st);
    }

    IntegratedStats stats = r128::compute_integrated(&g_meter);
    // Sanity check broadcast range [-45 LUFS, 0 LUFS]
    if (stats.integrated_lufs < -45.0 || stats.integrated_lufs > 0.0)
    {
        return 0xDEAD0001;
    }

    h = fnv1a64_i64(h, (long)(stats.integrated_lufs * 1000.0));
    h = fnv1a64_i64(h, (long)(stats.lra_db * 1000.0));
    h = fnv1a64_i64(h, (long)(stats.peak_dbfs * 1000.0));
    return h;
}
