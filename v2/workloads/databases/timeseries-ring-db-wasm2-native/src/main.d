module main;

import ring_tier;
import rrd_db;

@nogc nothrow:

enum size_t NUM_SERIES = 4;
__gshared MetricSeries[NUM_SERIES] g_series = void;

ulong splitmix64(ref ulong state)
{
    state += 0x9e3779b97f4a7c15UL;
    ulong z = state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

ulong fnv1aU64(ulong h, ulong v)
{
    h ^= v;
    return h * 0x0000_0100_0000_01b3UL;
}

ulong dblBits(double d)
{
    return *(cast(ulong*)&d);
}

extern (C) ulong benchmark()
{
    for (size_t s = 0; s < NUM_SERIES; s++)
    {
        g_series[s].init();
    }

    ulong rng = 0x5252_4444_425F_3132UL;
    const long t0 = 1_734_500_000L;

    // Phase 1: 48 hours of coarse telemetry (every 30s -> 5760 ticks, cascading into 1m & 1h rings)
    for (long step = 0; step < 5760; step++)
    {
        long ts = t0 + step * 30L;
        // Inject an occasional 90s telemetry dropout around step 2000
        if (step >= 2000 && step <= 2002) continue;

        for (size_t s = 0; s < NUM_SERIES; s++)
        {
            ulong r = splitmix64(rng);
            double base = 20.0 + cast(double)(s * 15);
            double wave = cast(double)((step + cast(long)(s * 17)) % 60) * 0.5;
            double noise = cast(double)(r & 0xFFUL) * 0.03125;
            g_series[s].record(ts, base + wave + noise);
        }
    }

    // Phase 2: High-resolution 1s burst over the final 10 minutes (600s, wrapping Tier 1s=300 twice)
    const long burstStart = t0 + 5760L * 30L;
    for (long sec = 0; sec < 600; sec++)
    {
        long ts = burstStart + sec;
        // Inject a small 2s heartbeat gap at sec==150 and an 8s outage at sec==410
        if (sec == 150 || sec == 151) continue;
        if (sec >= 410 && sec < 418) continue;

        for (size_t s = 0; s < NUM_SERIES; s++)
        {
            ulong r = splitmix64(rng);
            double v = 50.0 + cast(double)(s * 20) + cast(double)(r & 0x3FFUL) * 0.0625;
            g_series[s].record(ts, v);
            // Multiple sub-second samples on even seconds
            if ((sec & 3L) == 0)
            {
                g_series[s].record(ts, v + 1.25);
            }
        }
    }

    for (size_t s = 0; s < NUM_SERIES; s++)
    {
        g_series[s].flush();
    }

    long endTs = burstStart + 599L;
    ulong h = 0xcbf29ce484222325UL;

    for (size_t s = 0; s < NUM_SERIES; s++)
    {
        const ser = &g_series[s];
        // Verify ring capacities & cascade activity
        if (ser.tier1s.filled != TIER_1S_CAP || ser.tier1s.overwrites == 0)
        {
            return 0xDEAD000100000000UL + s;
        }
        if (ser.tier1m.filled != TIER_1M_CAP || ser.cascades1m < TIER_1M_CAP)
        {
            return 0xDEAD000200000000UL + s;
        }
        if (ser.tier1h.filled < 40 || ser.cascades1h < 40)
        {
            return 0xDEAD000300000000UL + s;
        }

        h = fnv1aU64(h, ser.ingestedSamples);
        h = fnv1aU64(h, ser.tier1s.overwrites);
        h = fnv1aU64(h, ser.tier1m.overwrites);
        h = fnv1aU64(h, ser.cascades1m);
        h = fnv1aU64(h, ser.cascades1h);

        // Query all 3 tiers: recent 3m (1s tier), recent 90m (1m tier), full 48h (1h tier)
        long[3] starts = [endTs - 180L, endTs - 5400L, t0];
        for (int w = 0; w < 3; w++)
        {
            for (int cf = 0; cf < 4; cf++)
            {
                double val = 0.0;
                uint samples = 0;
                int usedTier = ser.queryAuto(starts[w], endTs, cast(ConsolidationFn)cf, val, samples);
                if (usedTier != w || samples == 0)
                {
                    return 0xDEAD000400000000UL + (s * 16 + cast(size_t)(w * 4 + cf));
                }
                h = fnv1aU64(h, cast(ulong)usedTier);
                h = fnv1aU64(h, cast(ulong)samples);
                h = fnv1aU64(h, dblBits(val));
            }
        }
    }

    return h;
}
