const types = @import("types.zig");
const graph_mod = @import("graph_csr.zig");

const NUM_ACCOUNTS = types.NUM_ACCOUNTS;
const TemporalMultigraph = graph_mod.TemporalMultigraph;

pub const Rng = struct {
    state: u64,

    pub inline fn next(self: *Rng) u64 {
        self.state +%= 0x9e3779b97f4a7c15;
        var z = self.state;
        z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
        z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
        return z ^ (z >> 31);
    }

    pub inline fn bounded(self: *Rng, bound: u64) u64 {
        return self.next() % bound;
    }
};

pub fn populateFinancialLedger(g: *TemporalMultigraph) void {
    var rng = Rng{ .state = 0xA31_F14A_4C3_2026 };
    const base_ts: u32 = 1_760_000_000;
    const span_sec: u32 = 30 * 86_400; // 30-day transaction window

    // -------------------------------------------------------------------------
    // 1. Background commercial, retail, payroll & B2B settlement flows (360,000)
    // -------------------------------------------------------------------------
    var i: usize = 0;
    while (i < 360_000) : (i += 1) {
        const r1 = rng.next();
        const r2 = rng.next();
        // Skewed corporate/hub distribution on lower 4096 accounts + long tail
        const src: u32 = if ((r1 & 3) == 0)
            @intCast((r1 >> 8) % 4096)
        else
            @intCast((r1 >> 8) % NUM_ACCOUNTS);

        var dst: u32 = if ((r2 & 3) == 0)
            @intCast((r2 >> 8) % 4096)
        else
            @intCast((r2 >> 8) % NUM_ACCOUNTS);
        if (dst == src) dst = (src + 1) % @as(u32, NUM_ACCOUNTS);

        const ts: u32 = base_ts + @as(u32, @intCast(rng.bounded(span_sec)));
        const bucket = (r1 >> 4) & 7;
        const amount: i64 = switch (bucket) {
            0, 1, 2 => @intCast(1_500 + rng.bounded(35_000)),        // $15 - $365 retail
            3, 4 => @intCast(50_000 + rng.bounded(350_000)),          // $500 - $4,000 payroll/bill
            5, 6 => @intCast(1_200_000 + rng.bounded(8_000_000)),     // $12k - $92k B2B wire
            else => @intCast(400_000 + rng.bounded(350_000)),         // $4k - $7.5k normal
        };
        const flags: u32 = @intCast((r2 >> 3) & 3);
        g.addTx(src, dst, ts, amount, flags);
    }

    // -------------------------------------------------------------------------
    // 2. AML Typology A: Sub-threshold Smurfing / Structuring (120 collector rings)
    //    Each collector receives 8..14 cash/branch deposits in [$8,600..$9,940]
    //    within a 16-hour window, followed by consolidation outbound wires.
    // -------------------------------------------------------------------------
    var ring: usize = 0;
    while (ring < 120) : (ring += 1) {
        const collector: u32 = @intCast(50_000 + ring * 3);
        const start_ts: u32 = base_ts + @as(u32, @intCast((ring * 18_700) % (span_sec - 100_000)));
        const n_smurfs: usize = 8 + (ring % 7);
        var sum_cents: i64 = 0;

        for (0..n_smurfs) |s| {
            const mule: u32 = @intCast(10_000 + ((ring * 19 + s * 7) % 30_000));
            const amt: i64 = @intCast(860_000 + rng.bounded(134_000)); // $8,600 .. $9,940 (< $10k CTR!)
            const ts: u32 = start_ts + @as(u32, @intCast(s * 3_100 + rng.bounded(1_800)));
            g.addTx(mule, collector, ts, amt, 2); // cash_branch channel
            sum_cents += amt;
        }
        // Outbound split structuring from collector
        const out_a: u32 = @intCast(54_000 + ring);
        const out_b: u32 = @intCast(54_500 + ring);
        g.addTx(collector, out_a, start_ts + 62_000, @divTrunc(sum_cents * 48, 100), 0);
        g.addTx(collector, out_b, start_ts + 66_000, @divTrunc(sum_cents * 49, 100), 0);
    }

    // -------------------------------------------------------------------------
    // 3. AML Typology B: 2-Hop Causal Gather-Scatter Layering (90 hubs)
    //    Originator fans out to 6..10 shell mules, which reconsolidate into
    //    beneficiary within <= 36 hours preserving ~95% principal.
    // -------------------------------------------------------------------------
    var gs: usize = 0;
    while (gs < 90) : (gs += 1) {
        const origin: u32 = @intCast(56_000 + gs * 2);
        const beneficiary: u32 = @intCast(56_001 + gs * 2);
        const t0: u32 = base_ts + @as(u32, @intCast((gs * 24_300) % (span_sec - 150_000)));
        const fan: usize = 6 + (gs % 5);

        for (0..fan) |m| {
            const shell: u32 = @intCast(38_000 + gs * 11 + m);
            const leg1_amt: i64 = @intCast(910_000 + rng.bounded(80_000));
            const leg2_amt: i64 = @divTrunc(leg1_amt * 96, 100);
            const t_leg1 = t0 + @as(u32, @intCast(m * 900 + rng.bounded(400)));
            const t_leg2 = t_leg1 + @as(u32, @intCast(3_600 + rng.bounded(28_000)));
            g.addTx(origin, shell, t_leg1, leg1_amt, 1);
            g.addTx(shell, beneficiary, t_leg2, leg2_amt, 3);
        }
    }

    // -------------------------------------------------------------------------
    // 4. AML Typology C: Multi-Hop Peel Chains (64 chains of 7..10 hops)
    //    Each hop peels 1.5%..3.5% fee and forwards monotonically in time.
    // -------------------------------------------------------------------------
    var pc: usize = 0;
    while (pc < 64) : (pc += 1) {
        const hops: usize = 7 + (pc % 4);
        var cur_node: u32 = @intCast(58_000 + pc * 12);
        var cur_ts: u32 = base_ts + @as(u32, @intCast((pc * 31_000) % (span_sec - 200_000)));
        var cur_amt: i64 = @intCast(25_000_000 + rng.bounded(15_000_000)); // $250k..$400k

        for (0..hops) |h| {
            const nxt_node: u32 = @intCast(58_000 + pc * 12 + h + 1);
            const retain_bps: i64 = @intCast(965 + rng.bounded(24)); // 96.5% .. 98.8%
            const nxt_amt = @divTrunc(cur_amt * retain_bps, 1000);
            const peel_fee = cur_amt - nxt_amt;
            const fee_sink: u32 = @intCast(60_000 + ((pc * 7 + h) % 256));

            g.addTx(cur_node, nxt_node, cur_ts, nxt_amt, 3);
            g.addTx(cur_node, fee_sink, cur_ts + 120, peel_fee, 1);
            cur_node = nxt_node;
            cur_amt = nxt_amt;
            cur_ts += @as(u32, @intCast(1_800 + rng.bounded(18_000)));
        }
    }

    // -------------------------------------------------------------------------
    // 5. AML Typology D: Temporal Directed Round-Trip Cycles (80 cycles, len 3..5)
    //    Monotonically increasing timestamps returning >= 90% of initial principal.
    // -------------------------------------------------------------------------
    var cyc: usize = 0;
    while (cyc < 80) : (cyc += 1) {
        const clen: usize = 3 + (cyc % 3); // 3, 4, or 5
        var nodes: [5]u32 = undefined;
        for (0..clen) |k| {
            nodes[k] = @intCast(61_000 + cyc * 6 + k);
        }
        var cur_ts: u32 = base_ts + @as(u32, @intCast((cyc * 27_100) % (span_sec - 120_000)));
        var cur_amt: i64 = @intCast(8_000_000 + rng.bounded(4_000_000));

        for (0..clen) |k| {
            const u = nodes[k];
            const v = nodes[(k + 1) % clen];
            g.addTx(u, v, cur_ts, cur_amt, 0);
            cur_amt = @divTrunc(cur_amt * 98, 100);
            cur_ts += @as(u32, @intCast(1_200 + rng.bounded(9_000)));
        }
    }
}
