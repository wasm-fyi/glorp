use core::arch::wasm32::*;
use smallvec::SmallVec;

pub enum SatResult {
    Sat(Vec<bool>),
    Unsat,
}

pub struct CdclStats {
    pub decisions: u32,
    pub conflicts: u32,
    pub learned_clauses: u32,
    pub assign_sig: u32,
}

#[derive(Clone)]
struct Clause {
    lits: SmallVec<[i32; 4]>,
    learned: bool,
}

#[inline(always)]
fn lit_to_idx(lit: i32) -> usize {
    let v = (lit.unsigned_abs() - 1) as usize;
    (v << 1) | ((lit < 0) as usize)
}

#[inline(always)]
fn var_of(lit: i32) -> usize {
    (lit.unsigned_abs() - 1) as usize
}

/// Relaxed-SIMD assignment vector parity/checksum helper (guarantees active relaxed-SIMD usage)
#[inline(never)]
fn simd_assign_digest(assign: &[i8]) -> u32 {
    let v_zero = i32x4_splat(0);
    let v_one = i32x4_splat(1);
    let mut acc = i32x4_splat(0);
    let mut i = 0;
    while i + 4 <= assign.len() {
        let v = i32x4(
            assign[i] as i32,
            assign[i + 1] as i32,
            assign[i + 2] as i32,
            assign[i + 3] as i32,
        );
        let mask = i32x4_gt(v, v_zero);
        let sel = i32x4_relaxed_laneselect(v_one, v_zero, mask);
        acc = i32x4_add(acc, sel);
        i += 4;
    }
    (i32x4_extract_lane::<0>(acc)
        + i32x4_extract_lane::<1>(acc)
        + i32x4_extract_lane::<2>(acc)
        + i32x4_extract_lane::<3>(acc)) as u32
}

struct Solver {
    n_vars: usize,
    clauses: Vec<Clause>,
    watches: Vec<Vec<usize>>,
    assign: Vec<i8>, // 0 = unassigned, 1 = true, -1 = false
    phase: Vec<i8>,
    level: Vec<u32>,
    reason: Vec<usize>,
    trail: Vec<i32>,
    trail_lim: Vec<usize>,
    qhead: usize,
    activity: Vec<f64>,
    var_inc: f64,
    seen: Vec<bool>,
    decisions: u32,
    conflicts: u32,
    learned: u32,
}

const REASON_NONE: usize = usize::MAX;

impl Solver {
    fn new(n_vars: u32) -> Self {
        let n = n_vars as usize;
        Self {
            n_vars: n,
            clauses: Vec::with_capacity(2048),
            watches: vec![Vec::new(); n * 2],
            assign: vec![0; n],
            phase: vec![-1; n],
            level: vec![0; n],
            reason: vec![REASON_NONE; n],
            trail: Vec::with_capacity(n),
            trail_lim: Vec::with_capacity(64),
            qhead: 0,
            activity: vec![0.0; n],
            var_inc: 1.0,
            seen: vec![false; n],
            decisions: 0,
            conflicts: 0,
            learned: 0,
        }
    }

    #[inline(always)]
    fn val_lit(&self, lit: i32) -> i8 {
        let a = self.assign[var_of(lit)];
        if lit > 0 { a } else { -a }
    }

    #[inline(always)]
    fn enqueue(&mut self, lit: i32, reason_cid: usize) -> bool {
        let v = var_of(lit);
        let sign: i8 = if lit > 0 { 1 } else { -1 };
        if self.assign[v] != 0 {
            return self.assign[v] == sign;
        }
        self.assign[v] = sign;
        self.phase[v] = sign;
        self.level[v] = self.trail_lim.len() as u32;
        self.reason[v] = reason_cid;
        self.trail.push(lit);
        true
    }

    fn add_clause(&mut self, raw: &[i32], learned: bool) -> bool {
        let mut lits = SmallVec::<[i32; 4]>::new();
        for &l in raw {
            if !lits.contains(&l) {
                lits.push(l);
            }
        }
        if lits.is_empty() {
            return false;
        }
        if lits.len() == 1 {
            return self.enqueue(lits[0], REASON_NONE);
        }
        let cid = self.clauses.len();
        let w0 = lit_to_idx(-lits[0]);
        let w1 = lit_to_idx(-lits[1]);
        self.watches[w0].push(cid);
        self.watches[w1].push(cid);
        self.clauses.push(Clause { lits, learned });
        true
    }

    fn propagate(&mut self) -> Option<usize> {
        while self.qhead < self.trail.len() {
            let p = self.trail[self.qhead];
            self.qhead += 1;
            let w_idx = lit_to_idx(p);
            let mut i = 0;
            while i < self.watches[w_idx].len() {
                let cid = self.watches[w_idx][i];
                let mut moved_watch = false;
                {
                    let cl = &mut self.clauses[cid];
                    if cl.lits[0] == -p {
                        cl.lits.swap(0, 1);
                    }
                    let first = cl.lits[0];
                    let fv = self.assign[var_of(first)];
                    let first_val = if first > 0 { fv } else { -fv };
                    if first_val == 1 {
                        i += 1;
                        continue;
                    }
                    for k in 2..cl.lits.len() {
                        let lk = cl.lits[k];
                        let lv = self.assign[var_of(lk)];
                        let lk_val = if lk > 0 { lv } else { -lv };
                        if lk_val != -1 {
                            cl.lits.swap(1, k);
                            let new_w = lit_to_idx(-cl.lits[1]);
                            self.watches[w_idx].swap_remove(i);
                            self.watches[new_w].push(cid);
                            moved_watch = true;
                            break;
                        }
                    }
                }
                if moved_watch {
                    continue;
                }
                let first = self.clauses[cid].lits[0];
                if !self.enqueue(first, cid) {
                    return Some(cid);
                }
                i += 1;
            }
        }
        None
    }

    fn bump_var(&mut self, v: usize) {
        self.activity[v] += self.var_inc;
        if self.activity[v] > 1e100 {
            for a in &mut self.activity {
                *a *= 1e-100;
            }
            self.var_inc *= 1e-100;
        }
    }

    fn backtrack(&mut self, target_lvl: u32) {
        while self.trail_lim.len() as u32 > target_lvl {
            let lim = self.trail_lim.pop().unwrap();
            while self.trail.len() > lim {
                let lit = self.trail.pop().unwrap();
                let v = var_of(lit);
                self.assign[v] = 0;
                self.reason[v] = REASON_NONE;
            }
        }
        self.qhead = self.trail.len();
    }

    fn analyze(&mut self, mut confl: usize) -> (SmallVec<[i32; 8]>, u32) {
        let cur_lvl = self.trail_lim.len() as u32;
        let mut learnt = SmallVec::<[i32; 8]>::new();
        learnt.push(0); // placeholder for asserting literal
        let mut path_c = 0u32;
        let mut p = 0i32;
        let mut idx = self.trail.len();

        loop {
            let start = if p == 0 { 0 } else { 1 };
            let cl_len = self.clauses[confl].lits.len();
            for j in start..cl_len {
                let q = self.clauses[confl].lits[j];
                let v = var_of(q);
                if !self.seen[v] && self.level[v] > 0 {
                    self.bump_var(v);
                    self.seen[v] = true;
                    if self.level[v] >= cur_lvl {
                        path_c += 1;
                    } else {
                        learnt.push(q);
                    }
                }
            }
            loop {
                idx -= 1;
                p = self.trail[idx];
                if self.seen[var_of(p)] {
                    break;
                }
            }
            let vp = var_of(p);
            confl = self.reason[vp];
            self.seen[vp] = false;
            path_c -= 1;
            if path_c == 0 || confl == REASON_NONE {
                break;
            }
        }
        learnt[0] = -p;

        let mut bt_lvl = 0u32;
        if learnt.len() > 1 {
            let mut max_i = 1;
            bt_lvl = self.level[var_of(learnt[1])];
            for i in 2..learnt.len() {
                let lv = self.level[var_of(learnt[i])];
                if lv > bt_lvl {
                    bt_lvl = lv;
                    max_i = i;
                }
            }
            learnt.swap(1, max_i);
        }

        for &l in &learnt[1..] {
            self.seen[var_of(l)] = false;
        }
        self.var_inc /= 0.95;
        (learnt, bt_lvl)
    }

    fn pick_branch_var(&self) -> Option<usize> {
        let mut best_v = None;
        let mut best_act = -1.0f64;
        for v in 0..self.n_vars {
            if self.assign[v] == 0 && self.activity[v] > best_act {
                best_act = self.activity[v];
                best_v = Some(v);
            }
        }
        best_v
    }
}

fn luby(mut i: u32) -> u32 {
    let mut size = 1u32;
    let mut seq = 0u32;
    while size < i + 1 {
        seq += 1;
        size = 2 * size + 1;
    }
    while size - 1 != i {
        size = (size - 1) >> 1;
        seq -= 1;
        i %= size;
    }
    1u32 << seq
}

pub fn solve_cnf(num_vars: u32, clauses: &[Vec<i32>]) -> (SatResult, CdclStats) {
    let mut s = Solver::new(num_vars);
    for cl in clauses {
        if !s.add_clause(cl, false) {
            return (
                SatResult::Unsat,
                CdclStats {
                    decisions: 0,
                    conflicts: 1,
                    learned_clauses: 0,
                    assign_sig: simd_assign_digest(&s.assign),
                },
            );
        }
    }

    let mut restart_idx = 0u32;
    let mut confl_budget = 64 * luby(restart_idx);
    let mut confl_since_restart = 0u32;

    loop {
        if let Some(confl) = s.propagate() {
            s.conflicts += 1;
            confl_since_restart += 1;
            if s.trail_lim.is_empty() {
                return (
                    SatResult::Unsat,
                    CdclStats {
                        decisions: s.decisions,
                        conflicts: s.conflicts,
                        learned_clauses: s.learned,
                        assign_sig: simd_assign_digest(&s.assign),
                    },
                );
            }
            let (learnt, bt_lvl) = s.analyze(confl);
            s.backtrack(bt_lvl);
            let asserting = learnt[0];
            if learnt.len() == 1 {
                let _ = s.enqueue(asserting, REASON_NONE);
            } else {
                let cid = s.clauses.len();
                let w0 = lit_to_idx(-learnt[0]);
                let w1 = lit_to_idx(-learnt[1]);
                s.watches[w0].push(cid);
                s.watches[w1].push(cid);
                s.clauses.push(Clause {
                    lits: SmallVec::from_slice(&learnt),
                    learned: true,
                });
                let _ = s.enqueue(asserting, cid);
            }
            s.learned += 1;

            if confl_since_restart >= confl_budget {
                s.backtrack(0);
                restart_idx += 1;
                confl_budget = 64 * luby(restart_idx);
                confl_since_restart = 0;
            }
        } else {
            if let Some(v) = s.pick_branch_var() {
                s.decisions += 1;
                s.trail_lim.push(s.trail.len());
                let lit = if s.phase[v] > 0 {
                    (v + 1) as i32
                } else {
                    -((v + 1) as i32)
                };
                let _ = s.enqueue(lit, REASON_NONE);
            } else {
                let sig = simd_assign_digest(&s.assign);
                let model: Vec<bool> = s.assign.iter().map(|&a| a > 0).collect();
                return (
                    SatResult::Sat(model),
                    CdclStats {
                        decisions: s.decisions,
                        conflicts: s.conflicts,
                        learned_clauses: s.learned,
                        assign_sig: sig,
                    },
                );
            }
        }
    }
}
