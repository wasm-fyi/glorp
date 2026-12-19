use smallvec::SmallVec;

pub const NUM_LEVELS: usize = 12;

#[derive(Clone, Copy)]
pub struct RestingMmOrder {
    pub active: bool,
    pub ahead_qty: f64,
    pub own_qty: f64,
    pub behind_qty: f64,
    pub entry_microprice: f64,
    pub pred_fill_prob: f64,
}

impl RestingMmOrder {
    pub const fn empty() -> Self {
        Self {
            active: false,
            ahead_qty: 0.0,
            own_qty: 0.0,
            behind_qty: 0.0,
            entry_microprice: 0.0,
            pred_fill_prob: 0.0,
        }
    }
}

pub struct OrderBookState {
    pub mid_tick: i64,
    pub tick_size: f64,
    pub bid_depths: [f64; NUM_LEVELS],
    pub ask_depths: [f64; NUM_LEVELS],
    pub mm_bid: RestingMmOrder,
    pub mm_ask: RestingMmOrder,
    pub inventory: f64,
    pub cash_pnl: f64,
    pub fills_bid: u32,
    pub fills_ask: u32,
    pub brier_sum: f64,
    pub brier_count: u32,
    pub microprice_drift_sum: f64,
}

impl OrderBookState {
    pub fn new(mid_tick: i64, tick_size: f64) -> Self {
        let mut bid_depths = [0.0; NUM_LEVELS];
        let mut ask_depths = [0.0; NUM_LEVELS];
        for i in 0..NUM_LEVELS {
            let base = 18.0 + (i as f64) * 6.5;
            bid_depths[i] = base;
            ask_depths[i] = base;
        }
        Self {
            mid_tick,
            tick_size,
            bid_depths,
            ask_depths,
            mm_bid: RestingMmOrder::empty(),
            mm_ask: RestingMmOrder::empty(),
            inventory: 0.0,
            cash_pnl: 0.0,
            fills_bid: 0,
            fills_ask: 0,
            brier_sum: 0.0,
            brier_count: 0,
            microprice_drift_sum: 0.0,
        }
    }

    #[inline]
    pub fn best_bid_price(&self) -> f64 {
        (self.mid_tick as f64 - 0.5) * self.tick_size
    }

    #[inline]
    pub fn best_ask_price(&self) -> f64 {
        (self.mid_tick as f64 + 0.5) * self.tick_size
    }

    #[inline]
    pub fn queue_imbalance(&self) -> f64 {
        let qb = self.bid_depths[0] + 0.4 * self.bid_depths[1];
        let qa = self.ask_depths[0] + 0.4 * self.ask_depths[1];
        let denom = qb + qa;
        if denom <= 1e-9 {
            0.0
        } else {
            (qb - qa) / denom
        }
    }

    /// Computes Stoikov queue-imbalance microprice + Hawkes order-flow skew adjustment.
    #[inline]
    pub fn microprice(&self, buy_intensity: f64, sell_intensity: f64) -> f64 {
        let qb = self.bid_depths[0].max(0.5);
        let qa = self.ask_depths[0].max(0.5);
        let pb = self.best_bid_price();
        let pa = self.best_ask_price();
        let weighted = (pb * qa + pa * qb) / (qb + qa);
        let lam_imb = (buy_intensity - sell_intensity) / (buy_intensity + sell_intensity + 1.0);
        weighted + 0.25 * self.tick_size * libm::tanh(1.4 * lam_imb)
    }

    /// Estimates fill probability before mid-price adverse move using queue position & intensity ratio.
    pub fn estimate_fill_prob(&self, is_bid: bool, ahead: f64, lambda_hit: f64, lambda_opp: f64) -> f64 {
        let q_tot = if is_bid { self.bid_depths[0] } else { self.ask_depths[0] };
        let rel_pos = if q_tot > 1e-6 { (ahead / q_tot).clamp(0.0, 1.0) } else { 0.5 };
        let imb = self.queue_imbalance();
        let signed_imb = if is_bid { -imb } else { imb };
        let flow_ratio = lambda_hit / (lambda_hit + lambda_opp + 1e-6);
        let logit = 1.65 * (flow_ratio - 0.5) - 2.10 * rel_pos + 0.95 * signed_imb;
        1.0 / (1.0 + libm::exp(-logit))
    }

    pub fn place_or_refresh_mm(&mut self, buy_int: f64, sell_int: f64) {
        let mp = self.microprice(buy_int, sell_int);
        let inv_skew = (self.inventory / 40.0).clamp(-1.0, 1.0);

        if !self.mm_bid.active && inv_skew < 0.85 {
            let ahead = self.bid_depths[0];
            let own = 2.0;
            self.bid_depths[0] += own;
            self.mm_bid = RestingMmOrder {
                active: true,
                ahead_qty: ahead,
                own_qty: own,
                behind_qty: 0.0,
                entry_microprice: mp,
                pred_fill_prob: self.estimate_fill_prob(true, ahead, sell_int, buy_int),
            };
        }
        if !self.mm_ask.active && inv_skew > -0.85 {
            let ahead = self.ask_depths[0];
            let own = 2.0;
            self.ask_depths[0] += own;
            self.mm_ask = RestingMmOrder {
                active: true,
                ahead_qty: ahead,
                own_qty: own,
                behind_qty: 0.0,
                entry_microprice: mp,
                pred_fill_prob: self.estimate_fill_prob(false, ahead, buy_int, sell_int),
            };
        }
    }

    fn shift_book(&mut self, dir: i64, mp_now: f64) {
        // Cancel existing MM quotes cleanly when mid shifts
        if self.mm_bid.active {
            let err = 0.0 - self.mm_bid.pred_fill_prob;
            self.brier_sum += err * err;
            self.brier_count += 1;
            self.mm_bid.active = false;
        }
        if self.mm_ask.active {
            let err = 0.0 - self.mm_ask.pred_fill_prob;
            self.brier_sum += err * err;
            self.brier_count += 1;
            self.mm_ask.active = false;
        }

        self.mid_tick += dir;
        if dir > 0 {
            let mut new_asks = [0.0; NUM_LEVELS];
            for i in 0..(NUM_LEVELS - 1) {
                new_asks[i] = self.ask_depths[i + 1];
            }
            new_asks[NUM_LEVELS - 1] = 28.0;
            self.ask_depths = new_asks;

            let mut new_bids = [0.0; NUM_LEVELS];
            new_bids[0] = 10.0;
            for i in 1..NUM_LEVELS {
                new_bids[i] = self.bid_depths[i - 1];
            }
            self.bid_depths = new_bids;
        } else {
            let mut new_bids = [0.0; NUM_LEVELS];
            for i in 0..(NUM_LEVELS - 1) {
                new_bids[i] = self.bid_depths[i + 1];
            }
            new_bids[NUM_LEVELS - 1] = 28.0;
            self.bid_depths = new_bids;

            let mut new_asks = [0.0; NUM_LEVELS];
            new_asks[0] = 10.0;
            for i in 1..NUM_LEVELS {
                new_asks[i] = self.ask_depths[i - 1];
            }
            self.ask_depths = new_asks;
        }
        self.microprice_drift_sum += (dir as f64) * self.tick_size * 0.5 + (mp_now * 1e-6);
    }

    pub fn apply_market_order(&mut self, is_buy: bool, size: f64, mp_now: f64) {
        let mut rem = size;
        if is_buy {
            // Market buy consumes resting ask queue
            if self.mm_ask.active {
                let take_ahead = rem.min(self.mm_ask.ahead_qty);
                self.mm_ask.ahead_qty -= take_ahead;
                rem -= take_ahead;
                if rem > 1e-6 && self.mm_ask.ahead_qty <= 1e-6 {
                    let fill = rem.min(self.mm_ask.own_qty);
                    let px = self.best_ask_price();
                    self.cash_pnl += fill * px;
                    self.inventory -= fill;
                    self.mm_ask.own_qty -= fill;
                    rem -= fill;
                    if self.mm_ask.own_qty <= 1e-6 {
                        self.fills_ask += 1;
                        self.microprice_drift_sum += px - self.mm_ask.entry_microprice;
                        let err = 1.0 - self.mm_ask.pred_fill_prob;
                        self.brier_sum += err * err;
                        self.brier_count += 1;
                        self.mm_ask.active = false;
                    }
                }
                if rem > 1e-6 {
                    let take_behind = rem.min(self.mm_ask.behind_qty);
                    self.mm_ask.behind_qty -= take_behind;
                }
            }
            let depleted = size.min(self.ask_depths[0]);
            self.ask_depths[0] -= depleted;
            if self.ask_depths[0] <= 0.25 {
                self.shift_book(1, mp_now);
            }
        } else {
            // Market sell consumes resting bid queue
            if self.mm_bid.active {
                let take_ahead = rem.min(self.mm_bid.ahead_qty);
                self.mm_bid.ahead_qty -= take_ahead;
                rem -= take_ahead;
                if rem > 1e-6 && self.mm_bid.ahead_qty <= 1e-6 {
                    let fill = rem.min(self.mm_bid.own_qty);
                    let px = self.best_bid_price();
                    self.cash_pnl -= fill * px;
                    self.inventory += fill;
                    self.mm_bid.own_qty -= fill;
                    rem -= fill;
                    if self.mm_bid.own_qty <= 1e-6 {
                        self.fills_bid += 1;
                        self.microprice_drift_sum += self.mm_bid.entry_microprice - px;
                        let err = 1.0 - self.mm_bid.pred_fill_prob;
                        self.brier_sum += err * err;
                        self.brier_count += 1;
                        self.mm_bid.active = false;
                    }
                }
                if rem > 1e-6 {
                    let take_behind = rem.min(self.mm_bid.behind_qty);
                    self.mm_bid.behind_qty -= take_behind;
                }
            }
            let depleted = size.min(self.bid_depths[0]);
            self.bid_depths[0] -= depleted;
            if self.bid_depths[0] <= 0.25 {
                self.shift_book(-1, mp_now);
            }
        }
    }

    pub fn apply_limit_or_cancel(
        &mut self,
        is_bid_side: bool,
        is_add: bool,
        level: usize,
        qty: f64,
        mp_now: f64,
    ) {
        let lvl = level.min(NUM_LEVELS - 1);
        if is_bid_side {
            if is_add {
                self.bid_depths[lvl] += qty;
                if lvl == 0 && self.mm_bid.active {
                    self.mm_bid.behind_qty += qty;
                }
            } else {
                let cxl = qty.min(self.bid_depths[lvl] * 0.65);
                self.bid_depths[lvl] -= cxl;
                if lvl == 0 && self.mm_bid.active {
                    // Queue-position proportional cancellation hazard (ahead vs behind)
                    let tot = (self.mm_bid.ahead_qty + self.mm_bid.behind_qty).max(1e-6);
                    let ahead_share = self.mm_bid.ahead_qty / tot;
                    let cxl_ahead = (cxl * ahead_share * 0.85).min(self.mm_bid.ahead_qty);
                    self.mm_bid.ahead_qty -= cxl_ahead;
                    self.mm_bid.behind_qty = (self.mm_bid.behind_qty - (cxl - cxl_ahead)).max(0.0);
                }
                if lvl == 0 && self.bid_depths[0] <= 0.25 {
                    self.shift_book(-1, mp_now);
                }
            }
        } else if is_add {
            self.ask_depths[lvl] += qty;
            if lvl == 0 && self.mm_ask.active {
                self.mm_ask.behind_qty += qty;
            }
        } else {
            let cxl = qty.min(self.ask_depths[lvl] * 0.65);
            self.ask_depths[lvl] -= cxl;
            if lvl == 0 && self.mm_ask.active {
                let tot = (self.mm_ask.ahead_qty + self.mm_ask.behind_qty).max(1e-6);
                let ahead_share = self.mm_ask.ahead_qty / tot;
                let cxl_ahead = (cxl * ahead_share * 0.85).min(self.mm_ask.ahead_qty);
                self.mm_ask.ahead_qty -= cxl_ahead;
                self.mm_ask.behind_qty = (self.mm_ask.behind_qty - (cxl - cxl_ahead)).max(0.0);
            }
            if lvl == 0 && self.ask_depths[0] <= 0.25 {
                self.shift_book(1, mp_now);
            }
        }

        // Keep deeper levels topped up like real LP replenishment
        let mut replen: SmallVec<[f64; 4]> = SmallVec::new();
        for l in 2..6 {
            replen.push(0.15 * (l as f64));
        }
        for (idx, val) in replen.iter().enumerate() {
            let k = idx + 2;
            if self.bid_depths[k] < 12.0 {
                self.bid_depths[k] += *val;
            }
            if self.ask_depths[k] < 12.0 {
                self.ask_depths[k] += *val;
            }
        }
    }

    pub fn mark_to_market(&self) -> f64 {
        let mid_px = (self.mid_tick as f64) * self.tick_size;
        self.cash_pnl + self.inventory * mid_px
    }
}
