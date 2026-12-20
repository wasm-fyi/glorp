module timeseries;

import gorilla : bitsToDouble;

@nogc nothrow:

ulong splitmix64(ulong* state)
{
    *state += 0x9e3779b97f4a7c15UL;
    ulong z = *state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

// Pure deterministic sin approximation in [-pi, pi] via 9th-order Taylor polynomial.
double approxSin(double x)
{
    enum double PI = 3.14159265358979323846;
    enum double TWO_PI = 2.0 * PI;
    while (x > PI) x -= TWO_PI;
    while (x < -PI) x += TWO_PI;
    double x2 = x * x;
    return x * (1.0 - x2 / 6.0 * (1.0 - x2 / 20.0 * (1.0 - x2 / 42.0 * (1.0 - x2 / 72.0))));
}

void generateSeries(uint kind, ulong* tsOut, double* valOut, size_t count)
{
    ulong rng = 0x474f52494c4c4130UL + cast(ulong) kind * 0x101010101UL;
    ulong ts = 1700000000UL;

    for (size_t i = 0; i < count; i++)
    {
        ulong r = splitmix64(&rng);
        // Realistic 10s or 60s sampling cadence with jitter and occasional packet gap
        ulong step = 60;
        if (kind == 1) step = 15;
        if ((r & 31) == 0) step += (r >> 8) & 127;
        else if ((r & 7) == 0) step += ((r >> 16) & 3);
        if (i > 0) ts += step;
        tsOut[i] = ts;

        if (kind == 0)
        {
            // Slowly drifting quantized sensor temperature with plateaus (high zero-XOR & window reuse)
            if (i < 48 || (i >= 120 && i < 160))
                valOut[i] = 23.5;
            else
                valOut[i] = 23.5 + 0.125 * cast(double)((i / 4) & 15) + 0.015625 * approxSin(cast(double) i * 0.1);
        }
        else if (kind == 1)
        {
            // Smooth sinusoidal telemetry (voltage/current) with occasional spike
            double v = 12.0 + 0.85 * approxSin(cast(double) i * 0.08) + 0.02 * cast(double)(cast(int)(r & 7) - 3);
            if (i == 95 || i == 190) v += 4.75;
            valOut[i] = v;
        }
        else if (kind == 2)
        {
            // Monotonic counter + step resets (CPU user jiffies / cumulative bytes)
            double base = (i < 128) ? cast(double)(i * 1024) : cast(double)((i - 128) * 4096);
            valOut[i] = base + cast(double)(r & 0x3f) * 0.25;
        }
        else
        {
            // Mixed edge patterns: -0.0, +0.0, Inf, subnormal, qNaN, and high-entropy doubles
            if (i < 16)
            {
                static immutable ulong[8] edgeBits = [
                    0x0000_0000_0000_0000UL,
                    0x8000_0000_0000_0000UL,
                    0x3ff0_0000_0000_0000UL,
                    0x3ff0_0000_0000_0001UL,
                    0x7ff0_0000_0000_0000UL,
                    0xfff0_0000_0000_0000UL,
                    0x7ff8_0000_1234_5678UL,
                    0x0000_0000_0000_0001UL
                ];
                valOut[i] = bitsToDouble(edgeBits[i & 7]);
            }
            else
            {
                valOut[i] = 100.0 + cast(double)(cast(long)(r & 0xffff) - 32768) * 0.0001220703125;
            }
        }
    }
}
