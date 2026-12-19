use core::arch::wasm32::*;
use rand_chacha::rand_core::{RngCore, SeedableRng};
use rand_chacha::ChaCha8Rng;

#[derive(Clone)]
pub struct FlowShopInstance {
    pub n_jobs: usize,
    pub n_machines: usize,
    pub m_pad: usize,
    /// Row-major: job * m_pad + machine, padded with 0s up to m_pad (multiple of 4).
    pub proc_times: Vec<i32>,
    pub job_totals: Vec<i32>,
}

impl FlowShopInstance {
    pub fn generate(n_jobs: usize, n_machines: usize, seed: u64) -> Self {
        let mut rng = ChaCha8Rng::seed_from_u64(seed);
        let m_pad = (n_machines + 3) & !3;
        let mut proc_times = vec![0i32; n_jobs * m_pad];
        let mut job_totals = vec![0i32; n_jobs];

        for j in 0..n_jobs {
            let mut sum = 0i32;
            for k in 0..n_machines {
                let val = ((rng.next_u32() % 99) + 1) as i32;
                proc_times[j * m_pad + k] = val;
                sum += val;
            }
            job_totals[j] = sum;
        }
        Self {
            n_jobs,
            n_machines,
            m_pad,
            proc_times,
            job_totals,
        }
    }

    /// Exact makespan C_max and total flowtime sum(C_i) for a permutation `perm`.
    pub fn evaluate(&self, perm: &[usize]) -> (i32, i64) {
        let m = self.n_machines;
        let mut comp = vec![0i32; m];
        let mut flowtime = 0i64;
        for &job in perm {
            let row = &self.proc_times[job * self.m_pad..];
            comp[0] += row[0];
            for k in 1..m {
                let prev = comp[k - 1];
                let cur = comp[k];
                comp[k] = (if prev > cur { prev } else { cur }) + row[k];
            }
            flowtime += comp[m - 1] as i64;
        }
        (comp[m - 1], flowtime)
    }

    pub fn verify_perm(&self, perm: &[usize]) -> bool {
        if perm.len() != self.n_jobs {
            return false;
        }
        let mut seen = vec![false; self.n_jobs];
        for &j in perm {
            if j >= self.n_jobs || seen[j] {
                return false;
            }
            seen[j] = true;
        }
        true
    }
}

/// Reusable workspace for Taillard O(k * m) insertion evaluation.
pub struct TaillardWorkspace {
    pub e: Vec<i32>,
    pub q: Vec<i32>,
    pub f: Vec<i32>,
}

impl TaillardWorkspace {
    pub fn new(max_jobs: usize, m_pad: usize) -> Self {
        let rows = max_jobs + 2;
        Self {
            e: vec![0; rows * m_pad],
            q: vec![0; rows * m_pad],
            f: vec![0; m_pad],
        }
    }

    /// Precompute heads `e` and tails `q` for `seq` of length `k`, then evaluate
    /// inserting `cand_job` at every position `0..=k` in O(k * m) total time,
    /// returning `(best_pos, best_makespan)`.
    pub fn best_insertion(
        &mut self,
        inst: &FlowShopInstance,
        seq: &[usize],
        cand_job: usize,
    ) -> (usize, i32) {
        let k = seq.len();
        let m = inst.n_machines;
        let mp = inst.m_pad;

        // 1. Heads e[i][j] for i = 0..=k (e[0][*] = 0)
        self.e[..mp].fill(0);
        for i in 1..=k {
            let job = seq[i - 1];
            let p_row = &inst.proc_times[job * mp..];
            let prev_base = (i - 1) * mp;
            let cur_base = i * mp;
            self.e[cur_base] = self.e[prev_base] + p_row[0];
            for j in 1..m {
                let left = self.e[cur_base + j - 1];
                let up = self.e[prev_base + j];
                self.e[cur_base + j] = (if left > up { left } else { up }) + p_row[j];
            }
        }

        // 2. Tails q[i][j] for i = k down to 0 (q[k][*] = 0)
        self.q[k * mp..(k + 1) * mp].fill(0);
        for i in (0..k).rev() {
            let job = seq[i];
            let p_row = &inst.proc_times[job * mp..];
            let next_base = (i + 1) * mp;
            let cur_base = i * mp;
            self.q[cur_base + m - 1] = self.q[next_base + m - 1] + p_row[m - 1];
            for j in (0..m - 1).rev() {
                let right = self.q[cur_base + j + 1];
                let down = self.q[next_base + j];
                self.q[cur_base + j] = (if right > down { right } else { down }) + p_row[j];
            }
        }

        // 3. Evaluate all insertion positions pos = 0..=k using SIMD128 max(f + q)
        let cand_row = &inst.proc_times[cand_job * mp..];
        let mut best_pos = 0usize;
        let mut best_cmax = i32::MAX;

        for pos in 0..=k {
            let e_base = pos * mp;
            let q_base = pos * mp;
            self.f[0] = self.e[e_base] + cand_row[0];
            for j in 1..m {
                let left = self.f[j - 1];
                let up = self.e[e_base + j];
                self.f[j] = (if left > up { left } else { up }) + cand_row[j];
            }

            // Vectorized max_{j=0..m-1} (f[j] + q[pos][j])
            let mut vmax = i32x4_splat(0);
            let mut j = 0usize;
            while j < mp {
                let vf = unsafe { v128_load(self.f.as_ptr().add(j) as *const v128) };
                let vq = unsafe { v128_load(self.q.as_ptr().add(q_base + j) as *const v128) };
                let vsum = i32x4_add(vf, vq);
                vmax = i32x4_max(vmax, vsum);
                j += 4;
            }
            let cmax = i32x4_extract_lane::<0>(vmax)
                .max(i32x4_extract_lane::<1>(vmax))
                .max(i32x4_extract_lane::<2>(vmax))
                .max(i32x4_extract_lane::<3>(vmax));

            if cmax < best_cmax {
                best_cmax = cmax;
                best_pos = pos;
            }
        }

        (best_pos, best_cmax)
    }
}
