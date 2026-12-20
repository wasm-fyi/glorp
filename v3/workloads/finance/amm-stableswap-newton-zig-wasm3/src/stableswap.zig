const std = @import("std");

pub const N_COINS: usize = 4;
pub const PRECISION: u256 = 1_000_000_000_000_000_000; // 1e18
pub const FEE_DENOM: u256 = 10_000_000_000; // 1e10
pub const A_PRECISION: u256 = 100;

pub const ExchangeResult = struct {
    dy: u256,
    fee: u256,
    d_before: u256,
    d_after: u256,
    iters: u32,
};

pub const StablePool = struct {
    balances: [N_COINS]u256,
    rates: [N_COINS]u256,
    admin_balances: [N_COINS]u256,
    amp_precise: u256, // A * A_PRECISION
    fee: u256,         // e.g. 4_000_000 = 0.04%
    admin_fee: u256,   // e.g. 5_000_000_000 = 50% of fee
    total_supply: u256,

    pub fn init(
        initial_balances: [N_COINS]u256,
        rates: [N_COINS]u256,
        amp: u256,
        fee: u256,
        admin_fee: u256,
    ) StablePool {
        var pool = StablePool{
            .balances = initial_balances,
            .rates = rates,
            .admin_balances = .{ 0, 0, 0, 0 },
            .amp_precise = amp * A_PRECISION,
            .fee = fee,
            .admin_fee = admin_fee,
            .total_supply = 0,
        };
        const xp_vec = pool.xp();
        pool.total_supply = getD(xp_vec, pool.amp_precise).d;
        return pool;
    }

    pub fn xp(self: *const StablePool) [N_COINS]u256 {
        var res: [N_COINS]u256 = undefined;
        for (0..N_COINS) |i| {
            res[i] = (self.rates[i] * self.balances[i]) / PRECISION;
        }
        return res;
    }

    pub fn xpMem(self: *const StablePool, bals: [N_COINS]u256) [N_COINS]u256 {
        var res: [N_COINS]u256 = undefined;
        for (0..N_COINS) |i| {
            res[i] = (self.rates[i] * bals[i]) / PRECISION;
        }
        return res;
    }

    pub fn getD(xp_in: [N_COINS]u256, amp_precise: u256) struct { d: u256, iters: u32 } {
        var s: u256 = 0;
        for (xp_in) |x| s += x;
        if (s == 0) return .{ .d = 0, .iters = 0 };

        var d: u256 = s;
        const ann: u256 = amp_precise * N_COINS;

        var iters: u32 = 0;
        while (iters < 255) : (iters += 1) {
            var d_p: u256 = d;
            for (xp_in) |x| {
                d_p = (d_p * d) / (x * N_COINS + 1);
            }
            const d_prev = d;
            const num = ((ann * s) / A_PRECISION + d_p * N_COINS) * d;
            const den = ((ann - A_PRECISION) * d) / A_PRECISION + (N_COINS + 1) * d_p;
            d = num / den;

            if (d > d_prev) {
                if (d - d_prev <= 1) return .{ .d = d, .iters = iters + 1 };
            } else {
                if (d_prev - d <= 1) return .{ .d = d, .iters = iters + 1 };
            }
        }
        return .{ .d = d, .iters = iters };
    }

    pub fn getY(
        i: usize,
        j: usize,
        x: u256,
        xp_in: [N_COINS]u256,
        amp_precise: u256,
    ) struct { y: u256, d: u256, iters: u32 } {
        const d_res = getD(xp_in, amp_precise);
        const d = d_res.d;
        const ann = amp_precise * N_COINS;

        var c: u256 = d;
        var s_: u256 = 0;
        for (0..N_COINS) |k| {
            var x_k: u256 = undefined;
            if (k == i) {
                x_k = x;
            } else if (k != j) {
                x_k = xp_in[k];
            } else {
                continue;
            }
            s_ += x_k;
            c = (c * d) / (x_k * N_COINS);
        }
        c = (c * d * A_PRECISION) / (ann * N_COINS);
        const b = s_ + (d * A_PRECISION) / ann;

        var y: u256 = d;
        var iters: u32 = 0;
        while (iters < 255) : (iters += 1) {
            const y_prev = y;
            y = (y * y + c) / (2 * y + b - d);
            if (y > y_prev) {
                if (y - y_prev <= 1) return .{ .y = y, .d = d, .iters = iters + 1 + d_res.iters };
            } else {
                if (y_prev - y <= 1) return .{ .y = y, .d = d, .iters = iters + 1 + d_res.iters };
            }
        }
        return .{ .y = y, .d = d, .iters = iters + d_res.iters };
    }

    pub fn getYD(amp_precise: u256, i: usize, xp_in: [N_COINS]u256, d: u256) u256 {
        const ann = amp_precise * N_COINS;
        var c: u256 = d;
        var s_: u256 = 0;
        for (0..N_COINS) |k| {
            if (k != i) {
                const x_k = xp_in[k];
                s_ += x_k;
                c = (c * d) / (x_k * N_COINS);
            }
        }
        c = (c * d * A_PRECISION) / (ann * N_COINS);
        const b = s_ + (d * A_PRECISION) / ann;

        var y: u256 = d;
        var iters: u32 = 0;
        while (iters < 255) : (iters += 1) {
            const y_prev = y;
            y = (y * y + c) / (2 * y + b - d);
            if (y > y_prev) {
                if (y - y_prev <= 1) return y;
            } else {
                if (y_prev - y <= 1) return y;
            }
        }
        return y;
    }

    pub fn exchange(self: *StablePool, i: usize, j: usize, dx: u256) ExchangeResult {
        const xp_vec = self.xp();
        const x = xp_vec[i] + (dx * self.rates[i]) / PRECISION;
        const y_res = getY(i, j, x, xp_vec, self.amp_precise);
        const dy_scaled = xp_vec[j] - y_res.y - 1;
        const dy_fee = (dy_scaled * self.fee) / FEE_DENOM;

        const dy = ((dy_scaled - dy_fee) * PRECISION) / self.rates[j];
        var dy_admin_fee = (dy_fee * self.admin_fee) / FEE_DENOM;
        dy_admin_fee = (dy_admin_fee * PRECISION) / self.rates[j];

        self.balances[i] += dx;
        self.balances[j] -= (dy + dy_admin_fee);
        self.admin_balances[j] += dy_admin_fee;

        const d_after = getD(self.xp(), self.amp_precise).d;
        return .{
            .dy = dy,
            .fee = (dy_fee * PRECISION) / self.rates[j],
            .d_before = y_res.d,
            .d_after = d_after,
            .iters = y_res.iters,
        };
    }

    pub fn addLiquidity(self: *StablePool, amounts: [N_COINS]u256) u256 {
        const old_balances = self.balances;
        const d0 = getD(self.xpMem(old_balances), self.amp_precise).d;

        var new_balances = old_balances;
        for (0..N_COINS) |i| {
            new_balances[i] += amounts[i];
        }
        const d1 = getD(self.xpMem(new_balances), self.amp_precise).d;
        if (d1 <= d0) return 0;

        const ideal_fee = (self.fee * N_COINS) / (4 * (N_COINS - 1));
        var fees: [N_COINS]u256 = .{ 0, 0, 0, 0 };
        var adj_balances = new_balances;

        for (0..N_COINS) |i| {
            const ideal_balance = (d1 * old_balances[i]) / d0;
            const diff = if (ideal_balance > new_balances[i])
                ideal_balance - new_balances[i]
            else
                new_balances[i] - ideal_balance;
            fees[i] = (ideal_fee * diff) / FEE_DENOM;
            const admin_cut = (fees[i] * self.admin_fee) / FEE_DENOM;
            self.balances[i] = new_balances[i] - admin_cut;
            self.admin_balances[i] += admin_cut;
            adj_balances[i] = new_balances[i] - fees[i];
        }

        const d2 = getD(self.xpMem(adj_balances), self.amp_precise).d;
        const mint_amount = (self.total_supply * (d2 - d0)) / d0;
        self.total_supply += mint_amount;
        return mint_amount;
    }

    pub fn removeLiquidityOneCoin(self: *StablePool, token_amount: u256, i: usize) u256 {
        const xp_vec = self.xp();
        const d0 = getD(xp_vec, self.amp_precise).d;
        const d1 = d0 - (token_amount * d0) / self.total_supply;
        const new_y = getYD(self.amp_precise, i, xp_vec, d1);

        const ideal_fee = (self.fee * N_COINS) / (4 * (N_COINS - 1));
        var xp_reduced = xp_vec;
        for (0..N_COINS) |j| {
            const dx_expected = if (j == i)
                (xp_vec[j] * d1) / d0 - new_y
            else
                xp_vec[j] - (xp_vec[j] * d1) / d0;
            xp_reduced[j] -= (ideal_fee * dx_expected) / FEE_DENOM;
        }

        const new_y_fee = getYD(self.amp_precise, i, xp_reduced, d1);
        const dy = ((xp_reduced[i] - new_y_fee - 1) * PRECISION) / self.rates[i];
        const dy_0 = ((xp_vec[i] - new_y) * PRECISION) / self.rates[i];
        const fee_paid = if (dy_0 > dy) dy_0 - dy else 0;
        const admin_cut = (fee_paid * self.admin_fee) / FEE_DENOM;

        self.balances[i] -= (dy + admin_cut);
        self.admin_balances[i] += admin_cut;
        self.total_supply -= token_amount;
        return dy;
    }

    pub fn virtualPrice(self: *const StablePool) u256 {
        const d = getD(self.xp(), self.amp_precise).d;
        return (d * PRECISION) / self.total_supply;
    }

    // SIMD128 vector imbalance & deviation check across the 4-coin reserves
    pub fn reserveDeviationMetric(self: *const StablePool) i64 {
        const xp_vec = self.xp();
        const scaled: @Vector(4, i64) = .{
            @intCast(xp_vec[0] / PRECISION),
            @intCast(xp_vec[1] / PRECISION),
            @intCast(xp_vec[2] / PRECISION),
            @intCast(xp_vec[3] / PRECISION),
        };
        const total = @reduce(.Add, scaled);
        const mean: @Vector(4, i64) = @splat(@divTrunc(total, 4));
        const diff = scaled - mean;
        const abs_diff = @select(i64, diff < @as(@Vector(4, i64), @splat(0)), -diff, diff);
        return @reduce(.Add, abs_diff);
    }
};
