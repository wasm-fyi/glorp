module main;
import fraud_types;
import velocity;
import scorer;

FraudEngine g_engine;

fn ulong next_u64(ulong* state) @inline
{
    ulong z = (*state += 0x9e3779b97f4a7c15);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn ulong fnv1a_u64(ulong h, ulong v) @inline
{
    h ^= v;
    return h * 1099511628211;
}

fn ulong benchmark() @export("benchmark")
{
    velocity::init_cards(&g_engine, 0x243F6A8885A308D3);
    ulong rng = 0x13198A2E03707344;
    ulong h = 14695981039346656037;

    uint cur_ts = 100500;
    AuthEvent[4] batch;

    // 1536 batches x 4 events = 6,144 card authorization events
    for (int b = 0; b < 1536; b++)
    {
        for (int lane = 0; lane < 4; lane++)
        {
            ulong u0 = next_u64(&rng);
            ulong u1 = next_u64(&rng);

            ushort cid = (ushort)(u0 & (fraud_types::NUM_CARDS - 1));
            CardProfile* cp = &g_engine.cards[cid];

            cur_ts += (uint)(1 + ((u0 >> 8) & 15));
            uint ev_ts = cur_ts;

            // Inject realistic fraud patterns on ~12% of events: velocity bursts or impossible travel
            int pattern = (int)((u0 >> 16) & 31);
            float amt = cp.mean_amt * (0.4f + 1.4f * (float)(u1 & 255) / 255.0f);
            float lat = cp.last_lat + ((float)((int)((u1 >> 8) & 31) - 16) * 0.03f);
            float lon = cp.last_lon + ((float)((int)((u1 >> 16) & 31) - 16) * 0.03f);
            ushort country = cp.home_country;
            ushort mcc = (ushort)((u0 >> 24) & 31);
            char cnp = (char)((u1 >> 24) & 1);
            char night = (char)(((u1 >> 25) & 7) == 0 ? 1 : 0);

            if (pattern == 0 || pattern == 1)
            {
                // Velocity burst + high-risk MCC
                amt = cp.mean_amt * 3.8f;
                mcc = (ushort)(24 + (u0 & 7));
                cnp = 1;
            }
            else if (pattern == 2)
            {
                // Cross-border impossible travel jump
                lat = -lat + 15.0f;
                lon = lon + 85.0f;
                country = (ushort)((cp.home_country + 3) & 7);
                amt = cp.mean_amt * 2.2f;
            }

            batch[lane].card_id = cid;
            batch[lane].mcc = mcc;
            batch[lane].country = country;
            batch[lane].is_cnp = cnp;
            batch[lane].is_night = night;
            batch[lane].ts_sec = ev_ts;
            batch[lane].amount = amt;
            batch[lane].lat = lat;
            batch[lane].lon = lon;
        }

        Int4 pts = scorer::score_batch_4(&g_engine, &batch[0]);
        for (int lane = 0; lane < 4; lane++)
        {
            h = fnv1a_u64(h, (ulong)(uint)pts[lane]);
        }
    }

    for (int d = 0; d < 4; d++)
    {
        h = fnv1a_u64(h, (ulong)g_engine.decision_counts[d]);
    }
    return h;
}
