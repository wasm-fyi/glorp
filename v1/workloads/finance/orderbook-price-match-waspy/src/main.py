def benchmark() -> int:
    # 64 discrete price ticks (0..63)
    bid_qty: list[int] = [0] * 64
    ask_qty: list[int] = [0] * 64
    best_bid: int = -1
    best_ask: int = 64

    rng: int = 123457
    exec_vol: int = 0
    exec_notional: int = 0
    trades: int = 0

    order_idx: int = 0
    while order_idx < 1000:
        rng = (rng * 1597 + 51749) & 1048575
        side: int = (rng >> 16) & 1  # 0 = buy, 1 = sell
        px: int = 20 + ((rng >> 8) % 24)
        qty: int = 1 + ((rng >> 2) & 15)

        if side == 0:
            # Match against resting asks <= px (price priority)
            while qty > 0 and best_ask <= px and best_ask < 64:
                avail: int = ask_qty[best_ask]
                if avail == 0:
                    best_ask = best_ask + 1
                else:
                    fill: int = qty if qty < avail else avail
                    ask_qty[best_ask] = avail - fill
                    qty = qty - fill
                    exec_vol = exec_vol + fill
                    exec_notional = (exec_notional + fill * (100 + best_ask)) % 16777213
                    trades = trades + 1
                    if ask_qty[best_ask] == 0:
                        while best_ask < 64 and ask_qty[best_ask] == 0:
                            best_ask = best_ask + 1
            if qty > 0:
                bid_qty[px] = bid_qty[px] + qty
                if px > best_bid:
                    best_bid = px
        else:
            # Match against resting bids >= px (price priority)
            while qty > 0 and best_bid >= px and best_bid >= 0:
                avail2: int = bid_qty[best_bid]
                if avail2 == 0:
                    best_bid = best_bid - 1
                else:
                    fill2: int = qty if qty < avail2 else avail2
                    bid_qty[best_bid] = avail2 - fill2
                    qty = qty - fill2
                    exec_vol = exec_vol + fill2
                    exec_notional = (exec_notional + fill2 * (100 + best_bid)) % 16777213
                    trades = trades + 1
                    if bid_qty[best_bid] == 0:
                        while best_bid >= 0 and bid_qty[best_bid] == 0:
                            best_bid = best_bid - 1
            if qty > 0:
                ask_qty[px] = ask_qty[px] + qty
                if px < best_ask:
                    best_ask = px

        order_idx = order_idx + 1

    resting: int = 0
    p: int = 0
    while p < 64:
        resting = (resting + bid_qty[p] * (p + 1) + ask_qty[p] * (p + 3)) % 16777213
        p = p + 1
    return (exec_notional + exec_vol * 31 + trades * 17 + resting) % 16777213
