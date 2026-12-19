module main;
import clock_pro;

ClockProCache g_cache;

fn ulong splitmix64(ulong* state) @inline
{
    *state += 0x9E3779B97F4A7C15;
    ulong z = *state;
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
    return z ^ (z >> 31);
}

fn ulong fnv1a64(ulong h, ulong v) @inline
{
    h ^= v;
    return h * 1099511628211;
}

fn uint zipf_like_key(ulong* rng, uint domain)
{
    ulong r0 = splitmix64(rng);
    ulong r1 = splitmix64(rng);
    // Product of uniform [0, 1) variates creates realistic heavy-tailed skew
    double u = (double)(r0 & 0xFFFFFF) / 16777216.0;
    double v = (double)(r1 & 0xFFFFFF) / 16777216.0;
    double skewed = u * u * v;
    uint idx = (uint)(skewed * (double)domain);
    if (idx >= domain) idx = domain - 1;
    return 1000u + idx;
}

fn ulong benchmark() @export("benchmark")
{
    clock_pro::cache_init(&g_cache);
    ulong rng = 0xCAFEBABEDEADBEEF;
    ulong h = 14695981039346656037;

    // Phase 1: Zipfian web asset trace (6,000 requests over 3,000 objects)
    ulong phase1_hits = 0;
    for (int i = 0; i < 6000; i++)
    {
        uint k = zipf_like_key(&rng, 3000u);
        if (clock_pro::cache_access(&g_cache, k)) phase1_hits++;
    }
    h = fnv1a64(h, phase1_hits);
    h = fnv1a64(h, (ulong)g_cache.m_cold);
    h = fnv1a64(h, (ulong)(int)(g_cache.ewma_hit_rate * 100000.0));

    // Phase 2: Looping working set (560 hot pages cycled 8 times; > CAP_M=512)
    ulong phase2_hits = 0;
    for (int loop = 0; loop < 8; loop++)
    {
        for (uint j = 0; j < 560u; j++)
        {
            if (clock_pro::cache_access(&g_cache, 20000u + j)) phase2_hits++;
        }
    }
    h = fnv1a64(h, phase2_hits);
    h = fnv1a64(h, (ulong)g_cache.m_cold);
    h = fnv1a64(h, (ulong)(int)(g_cache.ewma_hit_rate * 100000.0));

    // Phase 3: Mixed Zipfian + bursty sequential scan pollution (7,500 requests)
    ulong phase3_hits = 0;
    uint scan_cursor = 100000u;
    for (int i = 0; i < 7500; i++)
    {
        uint k;
        if ((i % 3) == 0)
        {
            k = scan_cursor++;
        }
        else
        {
            k = zipf_like_key(&rng, 2000u);
        }
        if (clock_pro::cache_access(&g_cache, k)) phase3_hits++;
    }

    h = fnv1a64(h, phase3_hits);
    h = fnv1a64(h, g_cache.total_accesses);
    h = fnv1a64(h, g_cache.total_hits);
    h = fnv1a64(h, g_cache.test_hits);
    h = fnv1a64(h, g_cache.promotions);
    h = fnv1a64(h, g_cache.demotions);
    h = fnv1a64(h, g_cache.evictions);
    h = fnv1a64(h, (ulong)g_cache.m_cold);
    h = fnv1a64(h, (ulong)g_cache.count_hot);
    h = fnv1a64(h, (ulong)g_cache.count_cold);
    h = fnv1a64(h, (ulong)g_cache.count_test);
    h = fnv1a64(h, (ulong)(int)(g_cache.ewma_hit_rate * 100000.0));
    return h;
}
