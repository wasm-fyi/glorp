use alloc::vec;
use alloc::vec::Vec;
use core::arch::wasm32::*;
use rand_chacha::rand_core::RngCore;
use rand_chacha::ChaCha8Rng;
use smallvec::SmallVec;

use crate::env::GridEnv;

#[repr(align(16))]
#[derive(Clone, Copy)]
pub struct QRow {
    pub a: [f32; 4],
}

pub struct QTable {
    pub rows: Vec<QRow>,
}

impl QTable {
    pub fn new(num_states: usize) -> Self {
        Self {
            rows: vec![QRow { a: [0.0; 4] }; num_states],
        }
    }

    #[inline]
    pub fn max_q(&self, s: usize) -> f32 {
        unsafe {
            let v = v128_load(self.rows[s].a.as_ptr() as *const v128);
            // Swap upper/lower 64-bit halves and take f32x4_max, then compare lane 0 & 1
            let hi = i64x2_shuffle::<1, 0>(v, v);
            let m2 = f32x4_max(v, hi);
            let m1 = i32x4_shuffle::<1, 0, 3, 2>(m2, m2);
            let m = f32x4_max(m2, m1);
            f32x4_extract_lane::<0>(m)
        }
    }

    #[inline]
    pub fn best_action(&self, s: usize) -> usize {
        let q = &self.rows[s].a;
        let mut best_i = 0usize;
        let mut best_v = q[0];
        for i in 1..4 {
            if q[i] > best_v {
                best_v = q[i];
                best_i = i;
            }
        }
        best_i
    }

    pub fn choose_eps_greedy(&self, s: usize, eps_pct: u32, rng: &mut ChaCha8Rng) -> usize {
        if (rng.next_u32() % 1000) < eps_pct * 10 {
            (rng.next_u32() as usize) & 3
        } else {
            self.best_action(s)
        }
    }
}

#[derive(Clone, Copy)]
pub struct TraceEntry {
    pub state: u16,
    pub action: u8,
    pub trace: f32,
}

pub struct TrainStats {
    pub avg_last100_return: f32,
    pub total_return: f32,
    pub greedy_steps: usize,
    pub greedy_reached: bool,
    pub peak_active_traces: usize,
}

pub fn train_qlearning(
    env: &GridEnv,
    episodes: usize,
    alpha: f32,
    gamma: f32,
    eps_pct: u32,
    rng: &mut ChaCha8Rng,
) -> (QTable, TrainStats) {
    let mut qt = QTable::new(env.num_states());
    let mut total_ret = 0.0f32;
    let mut last100_ret = 0.0f32;
    let last_start = episodes.saturating_sub(100);

    for ep in 0..episodes {
        let mut s = env.start;
        let mut ep_ret = 0.0f32;
        for _step in 0..250 {
            let a = qt.choose_eps_greedy(s, eps_pct, rng);
            let (ns, r, done) = env.step(s, a, Some(rng));
            ep_ret += r;
            let target = if done { r } else { r + gamma * qt.max_q(ns) };
            qt.rows[s].a[a] += alpha * (target - qt.rows[s].a[a]);
            s = ns;
            if done {
                break;
            }
        }
        total_ret += ep_ret;
        if ep >= last_start {
            last100_ret += ep_ret;
        }
    }

    let (greedy_steps, greedy_reached) = eval_greedy(env, &qt);
    (
        qt,
        TrainStats {
            avg_last100_return: last100_ret / 100.0,
            total_return: total_ret,
            greedy_steps,
            greedy_reached,
            peak_active_traces: 0,
        },
    )
}

pub fn train_sarsa_lambda(
    env: &GridEnv,
    episodes: usize,
    alpha: f32,
    gamma: f32,
    lambda: f32,
    eps_pct: u32,
    rng: &mut ChaCha8Rng,
) -> (QTable, TrainStats) {
    let mut qt = QTable::new(env.num_states());
    let mut traces: SmallVec<[TraceEntry; 64]> = SmallVec::new();
    let decay = gamma * lambda;
    let mut total_ret = 0.0f32;
    let mut last100_ret = 0.0f32;
    let last_start = episodes.saturating_sub(100);
    let mut peak_traces = 0usize;

    for ep in 0..episodes {
        traces.clear();
        let mut s = env.start;
        let mut a = qt.choose_eps_greedy(s, eps_pct, rng);
        let mut ep_ret = 0.0f32;

        for _step in 0..250 {
            let (ns, r, done) = env.step(s, a, Some(rng));
            ep_ret += r;
            let na = if done { 0 } else { qt.choose_eps_greedy(ns, eps_pct, rng) };
            let next_q = if done { 0.0 } else { qt.rows[ns].a[na] };
            let delta = r + gamma * next_q - qt.rows[s].a[a];

            // Replacing traces: clear competing actions in state s, set e(s, a) = 1.0
            let mut found = false;
            let mut idx = 0usize;
            while idx < traces.len() {
                if traces[idx].state as usize == s {
                    if traces[idx].action as usize == a {
                        traces[idx].trace = 1.0;
                        found = true;
                        idx += 1;
                    } else {
                        traces.swap_remove(idx);
                    }
                } else {
                    idx += 1;
                }
            }
            if !found {
                traces.push(TraceEntry {
                    state: s as u16,
                    action: a as u8,
                    trace: 1.0,
                });
            }
            if traces.len() > peak_traces {
                peak_traces = traces.len();
            }

            // Update Q along sparse active trace list & decay traces
            let step_lr = alpha * delta;
            let mut i = 0usize;
            while i < traces.len() {
                let ts = traces[i].state as usize;
                let ta = traces[i].action as usize;
                let e_val = traces[i].trace;
                qt.rows[ts].a[ta] += step_lr * e_val;
                let next_e = e_val * decay;
                if next_e < 1.0e-4 {
                    traces.swap_remove(i);
                } else {
                    traces[i].trace = next_e;
                    i += 1;
                }
            }

            s = ns;
            a = na;
            if done {
                break;
            }
        }

        total_ret += ep_ret;
        if ep >= last_start {
            last100_ret += ep_ret;
        }
    }

    let (greedy_steps, greedy_reached) = eval_greedy(env, &qt);
    (
        qt,
        TrainStats {
            avg_last100_return: last100_ret / 100.0,
            total_return: total_ret,
            greedy_steps,
            greedy_reached,
            peak_active_traces: peak_traces,
        },
    )
}

pub fn eval_greedy(env: &GridEnv, qt: &QTable) -> (usize, bool) {
    let mut s = env.start;
    for step in 1..=100 {
        let a = qt.best_action(s);
        let (ns, _r, done) = env.step(s, a, None);
        s = ns;
        if done {
            return (step, true);
        }
    }
    (100, false)
}
