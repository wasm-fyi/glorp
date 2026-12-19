module main;
import market;

const int SIM_TICKS = 120;

market::EconomyState g_eco;

fn ulong fnv1a64(ulong h, ulong v) @inline
{
    h ^= v;
    h *= 1099511628211;
    return h;
}

fn ulong benchmark() @export("benchmark")
{
    market::init_economy(&g_eco);

    ulong hash = 14695981039346656037;

    for (int tick = 0; tick < SIM_TICKS; tick++)
    {
        market::run_agent_production_simd(&g_eco);
        market::submit_orders(&g_eco);
        market::clear_order_books(&g_eco);
        market::step_caravans(&g_eco);

        if ((tick & 15) == 15)
        {
            // Sample regional price vector using SIMD128 accumulation.
            float[<4>] sum0 = { 0.0f, 0.0f, 0.0f, 0.0f };
            float[<4>] sum1 = { 0.0f, 0.0f, 0.0f, 0.0f };
            for (int t = 0; t < market::NUM_TOWNS; t++)
            {
                float[<4>] p0 = {
                    g_eco.towns[t].books[0].ema_price,
                    g_eco.towns[t].books[1].ema_price,
                    g_eco.towns[t].books[2].ema_price,
                    g_eco.towns[t].books[3].ema_price,
                };
                float[<4>] p1 = {
                    g_eco.towns[t].books[4].ema_price,
                    g_eco.towns[t].books[5].ema_price,
                    g_eco.towns[t].books[6].ema_price,
                    g_eco.towns[t].books[7].ema_price,
                };
                sum0 += p0;
                sum1 += p1;
            }
            for (int k = 0; k < 4; k++)
            {
                hash = fnv1a64(hash, (ulong)(long)(sum0[k] * 100.0f));
                hash = fnv1a64(hash, (ulong)(long)(sum1[k] * 100.0f));
            }
        }
    }

    // Verify all towns maintain positive clearing prices and non-negative agent cash.
    for (int t = 0; t < market::NUM_TOWNS; t++)
    {
        for (int g = 0; g < market::NUM_GOODS; g++)
        {
            float p = g_eco.towns[t].books[g].ema_price;
            if (p <= 0.0f || p > 1000.0f) return 0xDEAD0001;
            hash = fnv1a64(hash, (ulong)(long)(p * 1000.0f));
        }
    }
    for (int a = 0; a < market::NUM_AGENTS; a++)
    {
        if (g_eco.agents[a].cash < -0.01f) return 0xDEAD0002;
        hash = fnv1a64(hash, (ulong)(long)(g_eco.agents[a].cash * 100.0f));
    }
    for (int c = 0; c < market::NUM_CARAVANS; c++)
    {
        hash = fnv1a64(hash, (ulong)(long)(g_eco.caravans[c].total_profit * 100.0f));
    }

    hash = fnv1a64(hash, g_eco.total_trades);
    hash = fnv1a64(hash, (ulong)(long)(g_eco.total_volume_value * 10.0f));
    return hash;
}
