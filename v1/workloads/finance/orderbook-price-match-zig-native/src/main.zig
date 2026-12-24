const LEVELS: usize = 64;

var bid_qty: [LEVELS]u32 = undefined;
var ask_qty: [LEVELS]u32 = undefined;
var bid_snap: [LEVELS]u32 = undefined;

fn lcg(s: *u32) u32 {
    s.* = s.* *% 1664525 +% 1013904223;
    return s.*;
}

export fn benchmark() u32 {
    for (0..LEVELS) |i| {
        bid_qty[i] = if (i < 30) @intCast(10 + (i % 7) * 5) else 0;
        ask_qty[i] = if (i >= 32) @intCast(10 + (i % 5) * 6) else 0;
    }

    var rng: u32 = 0x77771234;
    var best_bid: i32 = 29;
    var best_ask: i32 = 32;
    var exec_vol: u32 = 0;
    var exec_notional: u32 = 0;

    for (0..2048) |_| {
        const r = lcg(&rng);
        const is_buy = (r & 1) == 0;
        const price: i32 = @intCast(16 + ((r >> 8) % 32));
        var qty: u32 = 1 + ((r >> 16) % 25);

        if (is_buy) {
            while (qty > 0 and best_ask < @as(i32, @intCast(LEVELS)) and best_ask <= price) {
                const idx: usize = @intCast(best_ask);
                const avail = ask_qty[idx];
                if (avail == 0) {
                    best_ask += 1;
                    continue;
                }
                const fill = if (qty < avail) qty else avail;
                ask_qty[idx] -= fill;
                qty -= fill;
                exec_vol +%= fill;
                exec_notional +%= fill *% @as(u32, @intCast(best_ask + 100));
                if (ask_qty[idx] == 0) best_ask += 1;
            }
            if (qty > 0) {
                const pidx: usize = @intCast(price);
                bid_qty[pidx] +%= qty;
                if (price > best_bid) best_bid = price;
            }
        } else {
            while (qty > 0 and best_bid >= 0 and best_bid >= price) {
                const idx: usize = @intCast(best_bid);
                const avail = bid_qty[idx];
                if (avail == 0) {
                    best_bid -= 1;
                    continue;
                }
                const fill = if (qty < avail) qty else avail;
                bid_qty[idx] -= fill;
                qty -= fill;
                exec_vol +%= fill;
                exec_notional +%= fill *% @as(u32, @intCast(best_bid + 100));
                if (bid_qty[idx] == 0) best_bid -= 1;
            }
            if (qty > 0) {
                const pidx: usize = @intCast(price);
                ask_qty[pidx] +%= qty;
                if (price < best_ask) best_ask = price;
            }
        }
    }

    @memcpy(bid_snap[0..LEVELS], bid_qty[0..LEVELS]);
    var h: u32 = exec_vol ^ (exec_notional *% 2654435761);
    for (0..LEVELS) |i| {
        h = (h *% 16777619) ^ (bid_snap[i] +% ask_qty[i]);
    }
    return h;
}
