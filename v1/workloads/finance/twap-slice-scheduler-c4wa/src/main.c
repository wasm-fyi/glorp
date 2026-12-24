extern int benchmark() {
    int *vol_w = (int *)1024;
    int *mkt_px = (int *)2048;
    int *mkt_vol = (int *)3072;
    int buckets = 32;
    int i;
    int ord;
    int total_w = 0;

    for (i = 0; i < buckets; i = i + 1) {
        int dist = i - 16;
        if (dist < 0) {
            dist = -dist;
        }
        vol_w[i] = 20 + (dist * dist) / 2;
        total_w = total_w + vol_w[i];
        mkt_px[i] = 10000 + ((i * 37) % 193) - 96;
        mkt_vol[i] = 400 + vol_w[i] * 12;
    }

    int acc = 0;
    int total_fees = 0;
    int total_slip = 0;

    for (ord = 0; ord < 24; ord = ord + 1) {
        int parent_qty = 1200 + ord * 175;
        int side = 1;
        if ((ord & 1) != 0) {
            side = -1;
        }
        int arrival_px = mkt_px[ord & 7];
        int rem = parent_qty;
        int ord_notional = 0;

        for (i = 0; i < buckets; i = i + 1) {
            int slice = (parent_qty * vol_w[i]) / total_w;
            if (i == buckets - 1) {
                slice = rem;
            }
            if (slice > rem) {
                slice = rem;
            }
            rem = rem - slice;

            int part_bps = (slice * 1000) / mkt_vol[i];
            int impact = (part_bps * 3) >> 3;
            int exec_px = mkt_px[i] + side * impact;
            int slip = side * (exec_px - arrival_px) * slice;
            int fee = (slice * exec_px) >> 12;

            ord_notional = ord_notional + slice * exec_px;
            total_slip = total_slip + (slip >> 6);
            total_fees = total_fees + fee;
        }
        acc = (acc * 31 + (ord_notional >> 8)) & 2147483647;
    }

    return acc ^ (total_fees * 17) ^ (total_slip * 13);
}
