use crate::lob::OrderBookState;

/// 4-dimensional Hawkes process channels:
/// 0 = Aggressive Buy (market buy)
/// 1 = Aggressive Sell (market sell)
/// 2 = Bid Limit / Cancel activity
/// 3 = Ask Limit / Cancel activity
pub const DIM: usize = 4;

#[derive(Clone, Copy)]
pub struct HawkesParams {
    pub mu: [f64; DIM],
    pub alpha: [[f64; DIM]; DIM],
    pub beta: [[f64; DIM]; DIM],
    pub imbalance_sens: f64,
}

pub struct HawkesEngine {
    pub params: HawkesParams,
    pub r_mat: [[f64; DIM]; DIM],
    pub last_lam: [f64; DIM],
    pub last_u_draw: f64,
    pub rng_state: u64,
    pub t_now: f64,
    pub event_counts: [u32; DIM],
    pub microprice_acc: f64,
}

impl HawkesEngine {
    pub fn new(params: HawkesParams, seed: u64) -> Self {
        Self {
            params,
            r_mat: [[0.0; DIM]; DIM],
            last_lam: [0.0; DIM],
            last_u_draw: 0.0,
            rng_state: seed,
            t_now: 0.0,
            event_counts: [0; DIM],
            microprice_acc: 0.0,
        }
    }

    #[inline]
    fn next_u64(&mut self) -> u64 {
        self.rng_state = self.rng_state.wrapping_add(0x9e3779b97f4a7c15);
        let mut z = self.rng_state;
        z = (z ^ (z >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94d049bb133111eb);
        z ^ (z >> 31)
    }

    #[inline]
    fn next_uniform(&mut self) -> f64 {
        let v = (self.next_u64() >> 11) as f64;
        ((v + 0.5) * (1.0 / 9007199254740992.0)).clamp(1e-12, 1.0 - 1e-12)
    }

    /// Queue-reactive intensities lambda_m(t, I_t) conditioned on bid-ask imbalance.
    pub fn update_intensities(&mut self, imbalance: f64) -> f64 {
        let s = self.params.imbalance_sens * imbalance;
        let mod_buy = libm::exp(s.clamp(-1.5, 1.5));
        let mod_sell = libm::exp((-s).clamp(-1.5, 1.5));

        let mut sum = 0.0;
        for m in 0..DIM {
            let mut ex = 0.0;
            for n in 0..DIM {
                ex += self.params.alpha[m][n] * self.r_mat[m][n];
            }
            let base = match m {
                0 => self.params.mu[0] * mod_buy,
                1 => self.params.mu[1] * mod_sell,
                2 => self.params.mu[2] * (1.0 - 0.35 * imbalance),
                _ => self.params.mu[3] * (1.0 + 0.35 * imbalance),
            };
            let val = (base + ex).max(0.05);
            self.last_lam[m] = val;
            sum += val;
        }
        sum
    }

    fn decay_r(&mut self, dt: f64) {
        for m in 0..DIM {
            for n in 0..DIM {
                let d = libm::exp(-self.params.beta[m][n] * dt);
                self.r_mat[m][n] *= d;
            }
        }
    }

    fn excite(&mut self, ev_type: usize) {
        for m in 0..DIM {
            self.r_mat[m][ev_type] += 1.0;
        }
    }
}

#[inline(never)]
fn halt_session(
    _eng: &mut HawkesEngine,
    _book: &mut OrderBookState,
    _rem_events: u32,
    acc_hash: u64,
) -> u64 {
    acc_hash
}

/// Mutual tail-recursive Ogata thinning loop compiled with `+tail-call` -> `return_call`.
/// Single exit point guarantees LLVM `-Oz` emits `return_call_indirect` / `return_call`
/// with O(1) call-stack depth.
#[inline(never)]
pub fn run_hawkes_session_tail(
    eng: &mut HawkesEngine,
    book: &mut OrderBookState,
    rem_events: u32,
    mut acc_hash: u64,
) -> u64 {
    if rem_events > 0 {
        loop {
            let imb = book.queue_imbalance();
            let lam_bar = eng.update_intensities(imb) * 1.25;

            let u1 = eng.next_uniform();
            let dt = -libm::log(u1) / lam_bar;
            eng.t_now += dt;
            eng.decay_r(dt);

            let imb_after = book.queue_imbalance();
            let lam_sum = eng.update_intensities(imb_after);

            let u2 = eng.next_uniform() * lam_bar;
            if u2 <= lam_sum {
                eng.last_u_draw = u2;
                break;
            }
            acc_hash ^= 0x9e3779b9;
        }
    }

    let next_fn: fn(&mut HawkesEngine, &mut OrderBookState, u32, u64) -> u64 =
        if rem_events == 0 {
            halt_session
        } else {
            dispatch_accepted_event_tail
        };
    next_fn(eng, book, rem_events, acc_hash)
}

#[inline(never)]
fn dispatch_accepted_event_tail(
    eng: &mut HawkesEngine,
    book: &mut OrderBookState,
    rem_events: u32,
    acc_hash: u64,
) -> u64 {
    let l0 = eng.last_lam[0];
    let l1 = eng.last_lam[1];
    let l2 = eng.last_lam[2];
    let u_draw = eng.last_u_draw;

    let mut ev_type = 3usize;
    let mut c = l0;
    if u_draw < c {
        ev_type = 0;
    } else {
        c += l1;
        if u_draw < c {
            ev_type = 1;
        } else {
            c += l2;
            if u_draw < c {
                ev_type = 2;
            }
        }
    }

    eng.event_counts[ev_type] += 1;
    eng.excite(ev_type);

    let mp = book.microprice(l0, l1);
    eng.microprice_acc += mp;

    let sz_draw = eng.next_uniform();
    let qty = 1.0 + libm::floor(sz_draw * 5.0);

    match ev_type {
        0 => book.apply_market_order(true, qty, mp),
        1 => book.apply_market_order(false, qty, mp),
        2 => {
            let lvl = (eng.next_u64() % 4) as usize;
            let is_add = (eng.next_u64() % 10) < 5;
            book.apply_limit_or_cancel(true, is_add, lvl, qty * 1.5, mp);
        }
        _ => {
            let lvl = (eng.next_u64() % 4) as usize;
            let is_add = (eng.next_u64() % 10) < 5;
            book.apply_limit_or_cancel(false, is_add, lvl, qty * 1.5, mp);
        }
    }

    book.place_or_refresh_mm(l0, l1);

    let q_mp = (mp * 10000.0) as i64 as u64;
    let next_hash = acc_hash
        .wrapping_mul(1099511628211)
        ^ q_mp
        ^ ((ev_type as u64) << 40);

    run_hawkes_session_tail(eng, book, rem_events - 1, next_hash)
}
