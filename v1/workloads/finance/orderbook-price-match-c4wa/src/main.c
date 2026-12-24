extern int benchmark() {
    int *bid_q = (int *)1024;
    int *ask_q = (int *)2048;
    int levels = 128;
    int i;

    for (i = 0; i < levels; i = i + 1) {
        bid_q[i] = 0;
        ask_q[i] = 0;
    }

    int best_bid = -1;
    int best_ask = levels;
    int seed = 51515;
    int exec_vol = 0;
    int notional = 0;
    int trades = 0;

    for (i = 0; i < 800; i = i + 1) {
        seed = (seed * 1103515245 + 12345) & 2147483647;
        int is_buy = (seed >> 16) & 1;
        int px = 48 + ((seed >> 8) & 31);
        int qty = 1 + ((seed >> 4) & 15);

        if (is_buy != 0) {
            for (; qty > 0 && best_ask <= px && best_ask < levels; ) {
                if (ask_q[best_ask] > 0) {
                    int fill = qty;
                    if (ask_q[best_ask] < fill) {
                        fill = ask_q[best_ask];
                    }
                    ask_q[best_ask] = ask_q[best_ask] - fill;
                    qty = qty - fill;
                    exec_vol = exec_vol + fill;
                    notional = notional + fill * best_ask;
                    trades = trades + 1;
                }
                if (ask_q[best_ask] == 0) {
                    best_ask = best_ask + 1;
                }
            }
            if (qty > 0) {
                bid_q[px] = bid_q[px] + qty;
                if (px > best_bid) {
                    best_bid = px;
                }
            }
        } else {
            for (; qty > 0 && best_bid >= px && best_bid >= 0; ) {
                if (bid_q[best_bid] > 0) {
                    int fill = qty;
                    if (bid_q[best_bid] < fill) {
                        fill = bid_q[best_bid];
                    }
                    bid_q[best_bid] = bid_q[best_bid] - fill;
                    qty = qty - fill;
                    exec_vol = exec_vol + fill;
                    notional = notional + fill * best_bid;
                    trades = trades + 1;
                }
                if (bid_q[best_bid] == 0) {
                    best_bid = best_bid - 1;
                }
            }
            if (qty > 0) {
                ask_q[px] = ask_q[px] + qty;
                if (px < best_ask) {
                    best_ask = px;
                }
            }
        }
    }

    int acc = exec_vol ^ (notional * 3) ^ (trades * 97);
    for (i = 0; i < levels; i = i + 1) {
        acc = (acc + bid_q[i] * (i + 1) - ask_q[i] * (i + 3)) & 2147483647;
    }
    return acc;
}
