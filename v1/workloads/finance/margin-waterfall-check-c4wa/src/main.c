extern int benchmark() {
    int *pos = (int *)1024;
    int *price = (int *)2048;
    int *haircut = (int *)2176;
    int *shock = (int *)2304;
    int *req_margin = (int *)2432;
    int portfolios = 24;
    int assets = 8;
    int p;
    int a;

    for (a = 0; a < assets; a = a + 1) {
        price[a] = 100 + a * 45;
        haircut[a] = 200 + a * 350;
        shock[a] = 400 + ((a * 7 + 3) % 8) * 250;
    }

    for (p = 0; p < portfolios; p = p + 1) {
        int gross = 0;
        for (a = 0; a < assets; a = a + 1) {
            int qty = 10 + ((p * 17 + a * 29) & 63);
            if (((p + a) & 3) == 0) {
                qty = -qty;
            }
            pos[p * assets + a] = qty;
            int v = qty * price[a];
            if (v < 0) {
                v = -v;
            }
            gross = gross + v;
        }
        req_margin[p] = (gross * 35) / 100;
    }

    int calls = 0;
    int total_shortfall = 0;
    int acc = 0;

    for (p = 0; p < portfolios; p = p + 1) {
        int tier1 = 0;
        int tier2 = 0;
        int tier3 = 0;
        int stress_loss = 0;

        for (a = 0; a < assets; a = a + 1) {
            int qty = pos[p * assets + a];
            int stressed_px = (price[a] * (10000 - shock[a])) / 10000;
            int mtm = qty * stressed_px;
            int delta = qty * (stressed_px - price[a]);
            if (delta < 0) {
                stress_loss = stress_loss - delta;
            }
            if (mtm > 0) {
                int coll = (mtm * (10000 - haircut[a])) / 10000;
                if (a < 2) {
                    tier1 = tier1 + coll;
                } else if (a < 5) {
                    tier2 = tier2 + coll;
                } else {
                    tier3 = tier3 + coll;
                }
            }
        }

        int need = req_margin[p] + (stress_loss >> 1);
        int avail = tier1 + tier2 + tier3;
        if (avail < need) {
            int sf = need - avail;
            calls = calls + 1;
            total_shortfall = total_shortfall + sf;
            acc = (acc * 31 + sf + p) & 2147483647;
        } else {
            acc = acc ^ ((avail - need) + p * 19);
        }
    }

    return acc ^ (calls * 997) ^ total_shortfall;
}
