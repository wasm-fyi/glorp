const BUCKETS: usize = 64;

var vol_profile: [BUCKETS]u32 = undefined;
var slice_qty: [BUCKETS]u32 = undefined;
var slice_copy: [BUCKETS]u32 = undefined;

export fn benchmark() u32 {
    // U-shaped intraday volume profile (higher at open and close).
    var total_prof: u32 = 0;
    for (0..BUCKETS) |i| {
        const dist: i32 = @as(i32, @intCast(i)) - 32;
        const abs_d: u32 = @intCast(if (dist < 0) -dist else dist);
        const w: u32 = 20 + (abs_d * abs_d) / 8;
        vol_profile[i] = w;
        total_prof += w;
    }

    var total_cost: u64 = 0;
    var total_fees: u64 = 0;
    var acc: u32 = 0x9e3779b9;

    // Schedule 32 institutional parent orders across the 64 time buckets.
    for (0..32) |ord| {
        const parent_qty: u32 = 50000 + @as(u32, @intCast(ord)) * 3750;
        var remaining: u32 = parent_qty;
        const base_price: u32 = 10000 + @as(u32, @intCast((ord * 137) % 500));

        for (0..BUCKETS) |b| {
            var q: u32 = if (b == BUCKETS - 1) remaining else @intCast((@as(u64, parent_qty) * vol_profile[b]) / total_prof);
            if (q > remaining) q = remaining;
            slice_qty[b] = q;
            remaining -= q;
        }

        @memcpy(slice_copy[0..BUCKETS], slice_qty[0..BUCKETS]);

        var cum_impact: u32 = 0;
        for (0..BUCKETS) |b| {
            const q = slice_copy[b];
            // Temporary + permanent market impact slippage in basis points.
            const temp_slip: u32 = (q * 3) / (vol_profile[b] * 4 + 1);
            cum_impact +%= temp_slip / 4;
            const drift: i32 = @as(i32, @intCast(((b * 7 + ord * 11) % 19))) - 9;
            const exec_px: u32 = @intCast(@as(i32, @intCast(base_price + temp_slip + cum_impact)) + drift);
            const notional: u64 = @as(u64, q) * exec_px;
            const fee: u64 = (notional * 2) / 10000; // 2 bps execution fee
            total_cost +%= notional;
            total_fees +%= fee;
            acc = (acc *% 31) ^ @as(u32, @truncate(notional >> 8));
        }
    }

    return acc ^ @as(u32, @truncate(total_cost)) ^ @as(u32, @truncate(total_fees *% 16777619));
}
