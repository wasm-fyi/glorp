module audio_gen;

@nogc nothrow:

double pureSin(double x)
{
    enum double PI = 3.14159265358979323846;
    enum double TWO_PI = 2.0 * PI;
    while (x > PI) x -= TWO_PI;
    while (x < -PI) x += TWO_PI;
    double x2 = x * x;
    return x * (1.0 - x2 / 6.0 * (1.0 - x2 / 20.0 * (1.0 - x2 / 42.0 * (1.0 - x2 / 72.0))));
}

ulong splitmix64(ulong* state)
{
    *state += 0x9e37_79b9_7f4a_7c15UL;
    ulong z = *state;
    z = (z ^ (z >> 30)) * 0xbf58_476d_1ce4_e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d0_49bb_1331_11ebUL;
    return z ^ (z >> 31);
}

short clampI16(double x)
{
    if (x > 32767.0) return 32767;
    if (x < -32768.0) return -32768;
    return cast(short)(x >= 0.0 ? x + 0.5 : x - 0.5);
}

// Generate 1 frame (512 stereo samples) of deterministic 16-bit PCM audio.
void generateStereoFrame(uint frameIdx, short* left, short* right, size_t n)
{
    enum double SR = 44100.0;
    enum double TWO_PI = 6.28318530717958647692;
    ulong rng = 0x464c_4143_3230_3236UL + cast(ulong) frameIdx * 0x9e37_79b9UL;

    for (size_t i = 0; i < n; i++)
    {
        double t = cast(double) i / SR;
        double sl = 0.0;
        double sr = 0.0;

        if (frameIdx == 0)
        {
            // Rich harmonic C-major7 chord with vibrato (high LPC predictability)
            double vib = 1.0 + 0.004 * pureSin(TWO_PI * 5.5 * t);
            sl = 9500.0 * pureSin(TWO_PI * 261.63 * vib * t)
               + 6200.0 * pureSin(TWO_PI * 329.63 * t)
               + 4100.0 * pureSin(TWO_PI * 392.00 * t)
               + 2200.0 * pureSin(TWO_PI * 493.88 * t);
            sr = 8800.0 * pureSin(TWO_PI * 261.63 * vib * t + 0.12)
               + 6400.0 * pureSin(TWO_PI * 329.63 * t + 0.08)
               + 4300.0 * pureSin(TWO_PI * 392.00 * t)
               + 1900.0 * pureSin(TWO_PI * 523.25 * t);
        }
        else if (frameIdx == 1)
        {
            // Transient drum-like attack + exponential chirp decay (exercises Rice partition adaptation)
            double env = 1.0;
            if (i < 64) env = cast(double) i / 64.0;
            else env = 1.0 / (1.0 + 0.02 * cast(double)(i - 64));
            double freq = 180.0 + 1800.0 * (cast(double) i / cast(double) n);
            double sig = env * 18000.0 * pureSin(TWO_PI * freq * t);
            double click = (i >= 60 && i < 72) ? (cast(double)(cast(int)(splitmix64(&rng) & 0xfff) - 2048) * 3.0) : 0.0;
            sl = sig + click;
            sr = sig * 0.85 - click * 0.5;
        }
        else if (frameIdx == 2)
        {
            // Correlated stereo formant-filtered pulse train + low-level TPDF dither (favors Mid-Side!)
            double f0 = 135.0;
            double sig = 0.0;
            for (int h = 1; h <= 6; h++)
            {
                double amp = 7500.0 / cast(double) h;
                sig += amp * pureSin(TWO_PI * f0 * cast(double) h * t);
            }
            int d1 = cast(int)(splitmix64(&rng) & 7) - 3;
            int d2 = cast(int)(splitmix64(&rng) & 7) - 3;
            sl = sig + cast(double) d1;
            sr = sig * 0.96 + cast(double) d2;
        }
        else
        {
            // Piecewise constant + linear ramp + step waves (favors Fixed predictors 0/1/2)
            if (i < 128)
            {
                sl = 1234.0;
                sr = -4321.0;
            }
            else if (i < 256)
            {
                sl = -8000.0 + cast(double)(i - 128) * 120.0;
                sr = 8000.0 - cast(double)(i - 128) * 115.0;
            }
            else if (i < 384)
            {
                sl = ((i & 15) < 8) ? 6000.0 : -6000.0;
                sr = ((i & 15) < 8) ? 5800.0 : -5800.0;
            }
            else
            {
                sl = cast(double)((i * i) & 0x1fff) - 4096.0;
                sr = -sl;
            }
        }

        left[i] = clampI16(sl);
        right[i] = clampI16(sr);
    }
}
