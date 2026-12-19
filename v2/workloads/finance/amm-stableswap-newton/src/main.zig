const std = @import("std");
const ss = @import("stableswap.zig");

const E18: u256 = 1_000_000_000_000_000_000;
const E6: u256 = 1_000_000;

fn fnvHashU256(h_in: u64, v: u256) u64 {
    var h = h_in;
    var x = v;
    for (0..4) |_| {
        const limb: u64 = @truncate(x);
        h = (h ^ limb) *% 1099511628211;
        x >>= 64;
    }
    return h;
}

fn verifyKat() bool {
    // 1. Balanced 4-pool: DAI(18), USDC(6), USDT(6), FRAX(18) with 1,000,000 each
    const rates = [ss.N_COINS]u256{
        E18,
        E18 * 1_000_000_000_000, // 1e30 -> 6 decimals scaled to 1e18
        E18 * 1_000_000_000_000,
        E18,
    };
    const bals = [ss.N_COINS]u256{
        1_000_000 * E18,
        1_000_000 * E6,
        1_000_000 * E6,
        1_000_000 * E18,
    };
    var pool = ss.StablePool.init(bals, rates, 200, 4_000_000, 5_000_000_000);
    const d0 = ss.StablePool.getD(pool.xp(), pool.amp_precise).d;
    const expected_d = 4_000_000 * E18;
    const diff = if (d0 > expected_d) d0 - expected_d else expected_d - d0;
    if (diff > 10) return false;

    // 2. Swap 10,000 DAI -> USDC; verify dy < 10,000 USDC and D_after >= D_before
    const sw = pool.exchange(0, 1, 10_000 * E18);
    if (sw.dy >= 10_000 * E6 or sw.dy < 9_990 * E6) return false;
    if (sw.d_after < sw.d_before) return false;

    // 3. Add imbalanced liquidity and withdraw single-coin -> round-trip < deposit
    const minted = pool.addLiquidity(.{ 50_000 * E18, 0, 0, 0 });
    if (minted == 0 or minted >= 50_000 * E18) return false;
    const withdrawn = pool.removeLiquidityOneCoin(minted, 0);
    if (withdrawn >= 50_000 * E18 or withdrawn < 49_900 * E18) return false;

    // 4. Virtual price strictly >= 1.0 * E18 due to accrued fees
    if (pool.virtualPrice() < E18) return false;

    return true;
}

export fn benchmark() u64 {
    if (!verifyKat()) return 0xDEAD0001;

    const rates = [ss.N_COINS]u256{
        E18,
        E18 * 1_000_000_000_000,
        E18 * 1_000_000_000_000,
        E18,
    };
    const dec_scales = [ss.N_COINS]u256{ E18, E6, E6, E18 };

    // Pool A: High-amplification pegged 4-pool (A=500)
    var pool_a = ss.StablePool.init(
        .{ 25_000_000 * E18, 25_000_000 * E6, 25_000_000 * E6, 25_000_000 * E18 },
        rates,
        500,
        4_000_000,
        5_000_000_000,
    );

    // Pool B: Depeg stress-test pool (A=120 ramping down to 40 under coin-3 outflow)
    var pool_b = ss.StablePool.init(
        .{ 10_000_000 * E18, 10_000_000 * E6, 10_000_000 * E6, 10_000_000 * E18 },
        rates,
        120,
        10_000_000, // 10 bps dynamic stress fee
        5_000_000_000,
    );

    var prng = std.Random.SplitMix64.init(0xA5A5_5A5A_1234_5678);
    var h: u64 = 14695981039346656037;

    for (0..180) |step| {
        const r1 = prng.next();
        const r2 = prng.next();

        // Pool A: balanced arbitrage + liquidity operations
        const i_a: usize = @intCast(r1 & 3);
        var j_a: usize = @intCast((r1 >> 2) & 3);
        if (j_a == i_a) j_a = (i_a + 1) & 3;
        const dx_a = (@as(u256, 5_000 + (r2 % 250_000))) * dec_scales[i_a];
        const res_a = pool_a.exchange(i_a, j_a, dx_a);
        h = fnvHashU256(h, res_a.dy);
        h = fnvHashU256(h, res_a.d_after);
        h = (h ^ @as(u64, res_a.iters)) *% 1099511628211;

        if (step % 15 == 0) {
            const add_amt = (@as(u256, 20_000 + (r2 % 40_000))) * dec_scales[step & 3];
            var amts: [ss.N_COINS]u256 = .{ 0, 0, 0, 0 };
            amts[step & 3] = add_amt;
            const lp = pool_a.addLiquidity(amts);
            h = fnvHashU256(h, lp);
            const out_c = pool_a.removeLiquidityOneCoin(lp / 2, (step + 2) & 3);
            h = fnvHashU256(h, out_c);
        }

        // Pool B: asymmetric depeg pressure selling coin 3 (FRAX) into USDC/DAI + A ramp
        if (step % 4 == 0 and pool_b.amp_precise > 40 * ss.A_PRECISION) {
            pool_b.amp_precise -= 2 * ss.A_PRECISION;
        }
        const i_b: usize = if ((r1 & 7) < 5) 3 else @intCast((r1 >> 4) & 3);
        const j_b: usize = if (i_b == 3) @intCast(r2 % 3) else 3;
        const dx_b = (@as(u256, 15_000 + (r2 % 180_000))) * dec_scales[i_b];
        const res_b = pool_b.exchange(i_b, j_b, dx_b);
        h = fnvHashU256(h, res_b.dy);
        h = (h ^ @as(u64, @bitCast(pool_b.reserveDeviationMetric()))) *% 1099511628211;
    }

    h = fnvHashU256(h, pool_a.virtualPrice());
    h = fnvHashU256(h, pool_b.virtualPrice());
    for (0..ss.N_COINS) |k| {
        h = fnvHashU256(h, pool_a.balances[k]);
        h = fnvHashU256(h, pool_b.admin_balances[k]);
    }
    return h;
}
