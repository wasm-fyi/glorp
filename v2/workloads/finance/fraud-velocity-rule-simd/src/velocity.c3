module velocity;
import fraud_types;
import geo_mcc;

fn void init_cards(FraudEngine* eng, ulong seed)
{
    eng.rng = seed;
    for (int d = 0; d < 4; d++) eng.decision_counts[d] = 0;

    ulong s = seed;
    for (int i = 0; i < fraud_types::NUM_CARDS; i++)
    {
        s = (s + 0x9e3779b97f4a7c15);
        ulong z = (s ^ (s >> 30)) * 0xbf58476d1ce4e5b9;
        z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
        z ^= (z >> 31);

        CardProfile* c = &eng.cards[i];
        float base = 45.0f + (float)(z & 255) * 1.15f;
        c.mean_amt = base;
        c.std_amt = base * 0.45f + 12.0f;
        c.limit_1m = base * 3.2f;
        c.limit_1h = base * 8.5f;
        c.limit_24h = base * 22.0f;
        c.home_country = (ushort)((z >> 8) & 7);
        c.last_country = c.home_country;
        c.last_lat = 25.0f + (float)((z >> 16) & 63) * 0.55f;
        c.last_lon = -120.0f + (float)((z >> 24) & 127) * 1.4f;
        c.last_ts = 100000;
        c.ring_head = 0;
        c.ring_count = 0;
    }
}

fn VelocitySummary eval_and_update_velocity(FraudEngine* eng, AuthEvent* ev)
{
    CardProfile* c = &eng.cards[ev.card_id];
    VelocitySummary vs;
    vs.spend_1m = ev.amount;
    vs.spend_1h = ev.amount;
    vs.spend_24h = ev.amount;
    vs.cnt_1m = 1;
    vs.cnt_1h = 1;
    vs.cnt_24h = 1;
    vs.same_mcc_1h = 0;

    uint dt_last = (ev.ts_sec > c.last_ts) ? (ev.ts_sec - c.last_ts) : 0;
    vs.geo_kmh = (c.ring_count > 0)
        ? geo_mcc::compute_geo_speed_kmh(c.last_lat, c.last_lon, ev.lat, ev.lon, dt_last)
        : 0.0f;

    int n = c.ring_count;
    for (int k = 0; k < n; k++)
    {
        uint ts = c.ring_ts[k];
        if (ev.ts_sec < ts) continue;
        uint age = ev.ts_sec - ts;
        float amt = c.ring_amt[k];
        if (age <= 60)
        {
            vs.spend_1m += amt;
            vs.cnt_1m++;
        }
        if (age <= 3600)
        {
            vs.spend_1h += amt;
            vs.cnt_1h++;
            if (c.ring_mcc[k] == ev.mcc) vs.same_mcc_1h++;
        }
        if (age <= 86400)
        {
            vs.spend_24h += amt;
            vs.cnt_24h++;
        }
    }

    // Push current auth into circular bucket ring
    int idx = c.ring_head;
    c.ring_ts[idx] = ev.ts_sec;
    c.ring_amt[idx] = ev.amount;
    c.ring_mcc[idx] = ev.mcc;
    c.ring_cnp[idx] = ev.is_cnp;
    c.ring_head = (idx + 1) & (fraud_types::RING_CAP - 1);
    if (c.ring_count < fraud_types::RING_CAP) c.ring_count++;

    c.last_ts = ev.ts_sec;
    c.last_lat = ev.lat;
    c.last_lon = ev.lon;
    c.last_country = ev.country;

    return vs;
}
