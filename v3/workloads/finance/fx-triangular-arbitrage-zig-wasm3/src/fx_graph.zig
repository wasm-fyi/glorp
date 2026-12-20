const std = @import("std");

pub const NUM_CCY: usize = 32;
pub const INF_WEIGHT: f64 = 1e30;

pub const QuoteEdge = struct {
    active: bool,
    rate: f64,      // effective net conversion rate (after spread & fee)
    weight: f64,    // -ln(rate)
    cap_usd: f64,   // top-of-book executable liquidity in USD
};

pub const FxGraph = struct {
    edges: [NUM_CCY][NUM_CCY]QuoteEdge,
    fair_usd: [NUM_CCY]f64, // USD value per 1 unit of currency i

    pub fn initBaseline(self: *FxGraph) void {
        // Approximate realistic USD value per 1 unit of each of 32 currencies
        const base_usd = [NUM_CCY]f64{
            1.0000, // 0: USD
            1.0850, // 1: EUR
            0.0065, // 2: JPY
            1.2700, // 3: GBP
            1.1320, // 4: CHF
            0.7350, // 5: CAD
            0.6620, // 6: AUD
            0.6080, // 7: NZD
            0.0955, // 8: SEK
            0.0938, // 9: NOK
            0.1454, // 10: DKK
            0.7460, // 11: SGD
            0.1280, // 12: HKD
            0.1385, // 13: CNH
            0.00073, // 14: KRW
            0.0312, // 15: TWD
            0.0120, // 16: INR
            0.0585, // 17: MXN
            0.1980, // 18: BRL
            0.0542, // 19: ZAR
            0.2520, // 20: PLN
            0.0310, // 21: TRY
            0.0432, // 22: CZK
            0.00275, // 23: HUF
            0.2710, // 24: ILS
            0.0278, // 25: THB
            0.2140, // 26: MYR
            0.000062, // 27: IDR
            0.0176, // 28: PHP
            0.00106, // 29: CLP
            0.00025, // 30: COP
            0.2723, // 31: AED
        };
        self.fair_usd = base_usd;

        for (0..NUM_CCY) |u| {
            for (0..NUM_CCY) |v| {
                self.edges[u][v] = .{
                    .active = false,
                    .rate = 0.0,
                    .weight = INF_WEIGHT,
                    .cap_usd = 0.0,
                };
            }
        }

        // Populate liquid cross quotes (majors fully connected, EM connected to G10 hubs)
        for (0..NUM_CCY) |u| {
            for (0..NUM_CCY) |v| {
                if (u == v) continue;
                const is_major_u = u < 12;
                const is_major_v = v < 12;
                if (!is_major_u and !is_major_v and ((u +% v) % 3 != 0)) continue;

                const spread_bps: f64 = if (is_major_u and is_major_v) 1.8 else 4.5;
                const eff = (self.fair_usd[u] / self.fair_usd[v]) * (1.0 - spread_bps * 1e-4);
                const cap: f64 = if (is_major_u and is_major_v) 2_500_000.0 else 450_000.0;
                self.setQuote(u, v, eff, cap);
            }
        }
    }

    pub fn setQuote(self: *FxGraph, u: usize, v: usize, eff_rate: f64, cap_usd: f64) void {
        if (u == v or eff_rate <= 0.0 or cap_usd <= 0.0) {
            self.edges[u][v].active = false;
            self.edges[u][v].weight = INF_WEIGHT;
            return;
        }
        self.edges[u][v] = .{
            .active = true,
            .rate = eff_rate,
            .weight = -@log(eff_rate),
            .cap_usd = cap_usd,
        };
    }
};
