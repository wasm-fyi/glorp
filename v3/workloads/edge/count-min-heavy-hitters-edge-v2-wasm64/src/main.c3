module main;
import sketch;

sketch::HeavyHitterMonitor g_mon;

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

fn ulong benchmark() @export("benchmark")
{
    sketch::monitor_init(&g_mon);
    ulong rng = 0x778899AABBCCDDEEu;
    ulong h = 14695981039346656037u;

    // 4 epochs of edge DDoS monitoring (6,000 flows per epoch = 24,000 events)
    for (uint epoch = 0; epoch < 4u; epoch++)
    {
        if (epoch > 0u)
        {
            sketch::decay_epoch_simd(&g_mon);
        }

        for (uint i = 0; i < 6000u; i++)
        {
            ulong r = splitmix64(&rng);
            uint prefix;
            uint weight;

            if ((i % 5u) == 0u)
            {
                // 8 heavy-hitter DDoS botnet /24 prefixes (rotating partially per epoch)
                uint bot_idx = (uint)(r & 7u);
                prefix = 0xC0A80000u | ((epoch * 3u + bot_idx) << 8);
                weight = 64u + (uint)((r >> 12) & 0xFFu);
            }
            else if ((i % 13u) == 0u)
            {
                // Medium CDN burst prefixes
                uint cdn_idx = (uint)((r >> 4) & 31u);
                prefix = 0x0A100000u | (cdn_idx << 8);
                weight = 16u + (uint)((r >> 16) & 0x3Fu);
            }
            else
            {
                // Long-tail benign internet /24 prefixes
                prefix = (uint)(r & 0xFFFFFF00u);
                weight = 1u + (uint)((r >> 32) & 0x7u);
            }

            uint est = sketch::observe_prefix(&g_mon, prefix, weight);
            if ((i & 31u) == 0u)
            {
                h = fnv1a64(h, (ulong)est);
            }
        }

        // Verify min-heap property and fold current top-K snapshot
        for (uint k = 0; k < g_mon.heap_len; k++)
        {
            uint left = (k << 1) + 1u;
            uint right = left + 1u;
            if (left < g_mon.heap_len && g_mon.heap[k].count > g_mon.heap[left].count) return 0xDEAD0001u;
            if (right < g_mon.heap_len && g_mon.heap[k].count > g_mon.heap[right].count) return 0xDEAD0002u;
            h = fnv1a64(h, (ulong)g_mon.heap[k].prefix);
            h = fnv1a64(h, (ulong)g_mon.heap[k].count);
        }
    }

    h = fnv1a64(h, g_mon.total_packets);
    h = fnv1a64(h, g_mon.total_bytes);
    h = fnv1a64(h, g_mon.heap_evictions);
    h = fnv1a64(h, (ulong)g_mon.heap_len);
    return h;
}
