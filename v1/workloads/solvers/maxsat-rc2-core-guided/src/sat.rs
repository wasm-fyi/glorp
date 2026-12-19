use alloc::vec;
use alloc::vec::Vec;
use fixedbitset::FixedBitSet;
use smallvec::SmallVec;

use crate::lit::{LBool, Lit, Var};

const CLAUSE_NONE: u32 = u32::MAX;

#[derive(Copy, Clone)]
struct Watch {
    blocker: Lit,
    cref: u32,
}

struct Clause {
    lits: SmallVec<[Lit; 4]>,
    learnt: bool,
    deleted: bool,
    lbd: u32,
    activity: f32,
}

/// Binary max-heap keyed by VSIDS variable activity.
struct VarHeap {
    heap: Vec<Var>,
    pos: Vec<u32>, // u32::MAX when not in heap
}

impl VarHeap {
    fn new() -> Self {
        Self {
            heap: Vec::new(),
            pos: Vec::new(),
        }
    }

    fn ensure_var(&mut self, v: Var) {
        let idx = v as usize;
        if idx >= self.pos.len() {
            self.pos.resize(idx + 1, u32::MAX);
        }
    }

    #[inline]
    fn in_heap(&self, v: Var) -> bool {
        (v as usize) < self.pos.len() && self.pos[v as usize] != u32::MAX
    }

    fn insert(&mut self, v: Var, activity: &[f64]) {
        self.ensure_var(v);
        if self.in_heap(v) {
            return;
        }
        let idx = self.heap.len() as u32;
        self.heap.push(v);
        self.pos[v as usize] = idx;
        self.sift_up(idx as usize, activity);
    }

    fn bump(&mut self, v: Var, activity: &[f64]) {
        if self.in_heap(v) {
            let i = self.pos[v as usize] as usize;
            self.sift_up(i, activity);
        }
    }

    fn pop(&mut self, activity: &[f64]) -> Option<Var> {
        if self.heap.is_empty() {
            return None;
        }
        let top = self.heap[0];
        let last = self.heap.pop().unwrap();
        self.pos[top as usize] = u32::MAX;
        if !self.heap.is_empty() {
            self.heap[0] = last;
            self.pos[last as usize] = 0;
            self.sift_down(0, activity);
        }
        Some(top)
    }

    fn sift_up(&mut self, mut i: usize, activity: &[f64]) {
        let v = self.heap[i];
        let v_act = activity[v as usize];
        while i > 0 {
            let p = (i - 1) >> 1;
            let pv = self.heap[p];
            if activity[pv as usize] >= v_act {
                break;
            }
            self.heap[i] = pv;
            self.pos[pv as usize] = i as u32;
            i = p;
        }
        self.heap[i] = v;
        self.pos[v as usize] = i as u32;
    }

    fn sift_down(&mut self, mut i: usize, activity: &[f64]) {
        let n = self.heap.len();
        let v = self.heap[i];
        let v_act = activity[v as usize];
        loop {
            let l = (i << 1) + 1;
            if l >= n {
                break;
            }
            let r = l + 1;
            let best = if r < n && activity[self.heap[r] as usize] > activity[self.heap[l] as usize]
            {
                r
            } else {
                l
            };
            let bv = self.heap[best];
            if v_act >= activity[bv as usize] {
                break;
            }
            self.heap[i] = bv;
            self.pos[bv as usize] = i as u32;
            i = best;
        }
        self.heap[i] = v;
        self.pos[v as usize] = i as u32;
    }
}

#[derive(Copy, Clone, Eq, PartialEq)]
pub enum SolveStatus {
    Sat,
    Unsat,
    Unknown,
}

#[derive(Default, Copy, Clone)]
pub struct SatStats {
    pub calls: u64,
    pub conflicts: u64,
    pub decisions: u64,
    pub propagations: u64,
    pub learnt_clauses: u64,
    pub db_reductions: u64,
}

/// Incremental CDCL SAT solver with 2-watched literals, 1-UIP learning, LBD reduction,
/// VSIDS heap, phase saving, Luby restarts, and exact assumption-core extraction.
pub struct SatSolver {
    num_vars: usize,
    ok: bool,
    clauses: Vec<Clause>,
    watches: Vec<Vec<Watch>>,
    assigns: Vec<LBool>,
    level: Vec<u32>,
    reason: Vec<u32>,
    saved_phase: Vec<bool>,
    activity: Vec<f64>,
    var_inc: f64,
    cla_inc: f32,
    order_heap: VarHeap,
    trail: Vec<Lit>,
    trail_lim: Vec<usize>,
    qhead: usize,
    seen: FixedBitSet,
    lbd_seen: Vec<u32>,
    lbd_stamp: u32,
    learnt_buf: Vec<Lit>,
    learnt_count: usize,
    max_learnts: usize,
    pub model: Vec<bool>,
    pub core: Vec<Lit>,
    pub stats: SatStats,
}

impl SatSolver {
    pub fn new(initial_vars: u32) -> Self {
        let mut s = Self {
            num_vars: 0,
            ok: true,
            clauses: Vec::new(),
            watches: Vec::new(),
            assigns: Vec::new(),
            level: Vec::new(),
            reason: Vec::new(),
            saved_phase: Vec::new(),
            activity: Vec::new(),
            var_inc: 1.0,
            cla_inc: 1.0,
            order_heap: VarHeap::new(),
            trail: Vec::new(),
            trail_lim: Vec::new(),
            qhead: 0,
            seen: FixedBitSet::with_capacity(initial_vars as usize + 64),
            lbd_seen: Vec::new(),
            lbd_stamp: 0,
            learnt_buf: Vec::new(),
            learnt_count: 0,
            max_learnts: 256,
            model: Vec::new(),
            core: Vec::new(),
            stats: SatStats::default(),
        };
        for _ in 0..initial_vars {
            s.new_var();
        }
        s
    }

    pub fn new_var(&mut self) -> Var {
        let v = self.num_vars as Var;
        self.num_vars += 1;
        self.watches.push(Vec::new());
        self.watches.push(Vec::new());
        self.assigns.push(LBool::Undef);
        self.level.push(0);
        self.reason.push(CLAUSE_NONE);
        self.saved_phase.push(false);
        self.activity.push(0.0);
        self.seen.grow(self.num_vars);
        self.order_heap.insert(v, &self.activity);
        v
    }

    #[inline]
    pub fn lit_val(&self, lit: Lit) -> LBool {
        let v = self.assigns[lit.var() as usize];
        if lit.is_neg() {
            v.negate()
        } else {
            v
        }
    }

    #[inline]
    fn decision_level(&self) -> usize {
        self.trail_lim.len()
    }

    #[inline]
    fn new_decision_level(&mut self) {
        self.trail_lim.push(self.trail.len());
    }

    #[inline]
    fn enqueue(&mut self, lit: Lit, from: u32) {
        let v = lit.var() as usize;
        self.assigns[v] = if lit.is_neg() {
            LBool::False
        } else {
            LBool::True
        };
        self.level[v] = self.decision_level() as u32;
        self.reason[v] = from;
        self.trail.push(lit);
    }

    fn cancel_until(&mut self, target_level: usize) {
        if self.decision_level() <= target_level {
            return;
        }
        let lim = self.trail_lim[target_level];
        while self.trail.len() > lim {
            let lit = self.trail.pop().unwrap();
            let v = lit.var();
            let vi = v as usize;
            self.saved_phase[vi] = !lit.is_neg();
            self.assigns[vi] = LBool::Undef;
            self.reason[vi] = CLAUSE_NONE;
            self.order_heap.insert(v, &self.activity);
        }
        self.qhead = lim;
        self.trail_lim.truncate(target_level);
    }

    fn attach_clause(&mut self, cref: u32) {
        let l0 = self.clauses[cref as usize].lits[0];
        let l1 = self.clauses[cref as usize].lits[1];
        self.watches[l0.not().idx()].push(Watch { blocker: l1, cref });
        self.watches[l1.not().idx()].push(Watch { blocker: l0, cref });
    }

    /// Add a permanent (hard) clause at decision level 0.
    pub fn add_clause(&mut self, raw: &[Lit]) -> bool {
        self.cancel_until(0);
        if !self.ok {
            return false;
        }
        let mut lits: SmallVec<[Lit; 4]> = SmallVec::new();
        for &l in raw {
            while (l.var() as usize) >= self.num_vars {
                self.new_var();
            }
            lits.push(l);
        }
        lits.sort_unstable();
        let mut j = 0usize;
        let mut prev: Option<Lit> = None;
        for i in 0..lits.len() {
            let l = lits[i];
            if let Some(p) = prev {
                if p == l {
                    continue;
                }
                if p == l.not() {
                    return true; // Tautology
                }
            }
            prev = Some(l);
            match self.lit_val(l) {
                LBool::True => return true, // Already satisfied at level 0
                LBool::False => continue,   // Falsified at level 0
                LBool::Undef => {
                    lits[j] = l;
                    j += 1;
                }
            }
        }
        lits.truncate(j);

        if lits.is_empty() {
            self.ok = false;
            return false;
        }
        if lits.len() == 1 {
            self.enqueue(lits[0], CLAUSE_NONE);
            if self.propagate().is_some() {
                self.ok = false;
                return false;
            }
            return true;
        }

        let cref = self.clauses.len() as u32;
        self.clauses.push(Clause {
            lits,
            learnt: false,
            deleted: false,
            lbd: 0,
            activity: 0.0,
        });
        self.attach_clause(cref);
        true
    }

    fn propagate(&mut self) -> Option<u32> {
        let mut conflict = None;
        while self.qhead < self.trail.len() {
            let p = self.trail[self.qhead];
            self.qhead += 1;
            self.stats.propagations += 1;

            let p_idx = p.idx();
            let mut ws = core::mem::take(&mut self.watches[p_idx]);
            let mut i = 0usize;
            let mut j = 0usize;
            let len = ws.len();
            let false_lit = p.not();

            while i < len {
                let w = ws[i];
                if self.lit_val(w.blocker) == LBool::True {
                    ws[j] = w;
                    j += 1;
                    i += 1;
                    continue;
                }
                let cref = w.cref;
                if self.clauses[cref as usize].deleted {
                    i += 1;
                    continue;
                }

                // Ensure false_lit is at position 1
                {
                    let c = &mut self.clauses[cref as usize];
                    if c.lits[0] == false_lit {
                        c.lits[0] = c.lits[1];
                        c.lits[1] = false_lit;
                    }
                }
                let first = self.clauses[cref as usize].lits[0];
                let new_w = Watch {
                    blocker: first,
                    cref,
                };
                if first != w.blocker && self.lit_val(first) == LBool::True {
                    ws[j] = new_w;
                    j += 1;
                    i += 1;
                    continue;
                }

                // Search for replacement watch in positions 2..len
                let mut found_idx = 0usize;
                let clen = self.clauses[cref as usize].lits.len();
                for k in 2..clen {
                    let cand = self.clauses[cref as usize].lits[k];
                    if self.lit_val(cand) != LBool::False {
                        found_idx = k;
                        break;
                    }
                }
                if found_idx != 0 {
                    let cand = self.clauses[cref as usize].lits[found_idx];
                    self.clauses[cref as usize].lits[1] = cand;
                    self.clauses[cref as usize].lits[found_idx] = false_lit;
                    self.watches[cand.not().idx()].push(Watch {
                        blocker: first,
                        cref,
                    });
                    i += 1;
                    continue;
                }

                // No replacement watch: keep watch on p
                ws[j] = new_w;
                j += 1;
                i += 1;

                if self.lit_val(first) == LBool::False {
                    conflict = Some(cref);
                    // Copy remaining watches untouched
                    while i < len {
                        ws[j] = ws[i];
                        j += 1;
                        i += 1;
                    }
                    self.qhead = self.trail.len();
                    break;
                } else {
                    self.enqueue(first, cref);
                }
            }
            ws.truncate(j);
            self.watches[p_idx] = ws;
        }
        conflict
    }

    fn bump_var(&mut self, v: Var) {
        let vi = v as usize;
        self.activity[vi] += self.var_inc;
        if self.activity[vi] > 1e100 {
            for a in &mut self.activity {
                *a *= 1e-100;
            }
            self.var_inc *= 1e-100;
        }
        self.order_heap.bump(v, &self.activity);
    }

    #[inline]
    fn decay_var_activity(&mut self) {
        self.var_inc *= 1.0 / 0.95;
    }

    fn bump_clause(&mut self, cref: u32) {
        let c = &mut self.clauses[cref as usize];
        if !c.learnt {
            return;
        }
        c.activity += self.cla_inc;
        if c.activity > 1e20 {
            for cl in &mut self.clauses {
                if cl.learnt {
                    cl.activity *= 1e-20;
                }
            }
            self.cla_inc *= 1e-20;
        }
    }

    #[inline]
    fn decay_clause_activity(&mut self) {
        self.cla_inc *= 1.0 / 0.999;
    }

    fn compute_lbd(&mut self, lits: &[Lit]) -> u32 {
        self.lbd_stamp = self.lbd_stamp.wrapping_add(1);
        if self.lbd_stamp == 0 {
            for x in &mut self.lbd_seen {
                *x = 0;
            }
            self.lbd_stamp = 1;
        }
        let stamp = self.lbd_stamp;
        let dl = self.decision_level() + 1;
        if self.lbd_seen.len() <= dl {
            self.lbd_seen.resize(dl + 8, 0);
        }
        let mut lbd = 0u32;
        for &l in lits {
            let lv = self.level[l.var() as usize] as usize;
            if lv > 0 && self.lbd_seen[lv] != stamp {
                self.lbd_seen[lv] = stamp;
                lbd += 1;
            }
        }
        lbd
    }

    /// 1-UIP conflict analysis with local learned-clause minimization.
    /// Populates `self.learnt_buf` and returns `(backjump_level, lbd)`.
    fn analyze(&mut self, mut confl: u32) -> (usize, u32) {
        self.learnt_buf.clear();
        self.learnt_buf.push(Lit(0)); // placeholder for asserting 1-UIP literal

        let cur_level = self.decision_level() as u32;
        let mut path_c = 0u32;
        let mut p: Option<Lit> = None;
        let mut trail_idx = self.trail.len();
        let mut to_clear: Vec<Var> = Vec::new();

        loop {
            if self.clauses[confl as usize].learnt {
                self.bump_clause(confl);
            }
            let start = if p.is_some() { 1 } else { 0 };
            let clen = self.clauses[confl as usize].lits.len();
            for j in start..clen {
                let q = self.clauses[confl as usize].lits[j];
                let v = q.var();
                let lv = self.level[v as usize];
                if lv > 0 && !self.seen.contains(v as usize) {
                    self.seen.insert(v as usize);
                    to_clear.push(v);
                    self.bump_var(v);
                    if lv >= cur_level {
                        path_c += 1;
                    } else {
                        self.learnt_buf.push(q);
                    }
                }
            }

            // Select next seen literal from the trail
            loop {
                trail_idx -= 1;
                let cand = self.trail[trail_idx];
                if self.seen.contains(cand.var() as usize) {
                    p = Some(cand);
                    break;
                }
            }
            let pv = p.unwrap().var();
            confl = self.reason[pv as usize];
            self.seen.set(pv as usize, false);
            path_c -= 1;
            if path_c == 0 {
                break;
            }
        }

        self.learnt_buf[0] = p.unwrap().not();

        // Simple local clause minimization: drop literals whose entire reason is already seen
        let mut j = 1usize;
        for i in 1..self.learnt_buf.len() {
            let l = self.learnt_buf[i];
            let r = self.reason[l.var() as usize];
            let redundant = if r == CLAUSE_NONE {
                false
            } else {
                let mut all_seen = true;
                let c = &self.clauses[r as usize];
                for &rl in &c.lits[1..] {
                    let rv = rl.var() as usize;
                    if self.level[rv] > 0 && !self.seen.contains(rv) {
                        all_seen = false;
                        break;
                    }
                }
                all_seen
            };
            if !redundant {
                self.learnt_buf[j] = l;
                j += 1;
            }
        }
        self.learnt_buf.truncate(j);

        for v in to_clear {
            self.seen.set(v as usize, false);
        }

        // Determine backjump level and move highest-level literal to index 1
        let bt_level = if self.learnt_buf.len() == 1 {
            0
        } else {
            let mut max_i = 1usize;
            let mut max_lv = self.level[self.learnt_buf[1].var() as usize];
            for i in 2..self.learnt_buf.len() {
                let lv = self.level[self.learnt_buf[i].var() as usize];
                if lv > max_lv {
                    max_lv = lv;
                    max_i = i;
                }
            }
            self.learnt_buf.swap(1, max_i);
            max_lv as usize
        };

        let lbd = if self.learnt_buf.len() <= 2 {
            self.learnt_buf.len() as u32
        } else {
            let tmp = core::mem::take(&mut self.learnt_buf);
            let val = self.compute_lbd(&tmp);
            self.learnt_buf = tmp;
            val
        };

        (bt_level, lbd)
    }

    /// Extract exact unsatisfiable core of assumptions when assumption `p` is falsified.
    fn analyze_final(&mut self, p: Lit) {
        self.core.clear();
        self.core.push(p);
        if self.decision_level() == 0 {
            return;
        }
        let pv = p.var() as usize;
        if self.level[pv] == 0 {
            return;
        }

        self.seen.insert(pv);
        let mut to_clear: Vec<usize> = vec![pv];
        let lim0 = self.trail_lim[0];
        let mut i = self.trail.len();
        while i > lim0 {
            i -= 1;
            let lit = self.trail[i];
            let v = lit.var() as usize;
            if self.seen.contains(v) {
                self.seen.set(v, false);
                let r = self.reason[v];
                if r == CLAUSE_NONE {
                    // Decision variable (must be one of the assumptions)
                    if lit != p {
                        self.core.push(lit);
                    }
                } else {
                    let c = &self.clauses[r as usize];
                    for &q in &c.lits[1..] {
                        let qv = q.var() as usize;
                        if self.level[qv] > 0 && !self.seen.contains(qv) {
                            self.seen.insert(qv);
                            to_clear.push(qv);
                        }
                    }
                }
            }
        }
        for v in to_clear {
            self.seen.set(v, false);
        }
    }

    fn add_learnt_clause(&mut self, lbd: u32) -> u32 {
        let mut sv = SmallVec::new();
        sv.extend_from_slice(&self.learnt_buf);
        let cref = self.clauses.len() as u32;
        self.clauses.push(Clause {
            lits: sv,
            learnt: true,
            deleted: false,
            lbd,
            activity: self.cla_inc,
        });
        self.attach_clause(cref);
        self.learnt_count += 1;
        self.stats.learnt_clauses += 1;
        cref
    }

    fn reduce_db(&mut self) {
        self.stats.db_reductions += 1;
        // Collect non-locked, non-glue learnt clauses
        let mut locked = FixedBitSet::with_capacity(self.clauses.len());
        for &lit in &self.trail {
            let r = self.reason[lit.var() as usize];
            if r != CLAUSE_NONE {
                locked.insert(r as usize);
            }
        }
        let mut cands: Vec<u32> = Vec::new();
        for (idx, cl) in self.clauses.iter().enumerate() {
            if cl.learnt && !cl.deleted && cl.lbd > 2 && cl.lits.len() > 2 && !locked.contains(idx)
            {
                cands.push(idx as u32);
            }
        }
        cands.sort_unstable_by(|&a, &b| {
            let ca = &self.clauses[a as usize];
            let cb = &self.clauses[b as usize];
            cb.lbd
                .cmp(&ca.lbd)
                .then_with(|| ca.activity.partial_cmp(&cb.activity).unwrap_or(core::cmp::Ordering::Equal))
        });
        let remove_cnt = cands.len() / 2;
        for &cref in &cands[..remove_cnt] {
            self.clauses[cref as usize].deleted = true;
            self.learnt_count = self.learnt_count.saturating_sub(1);
        }
    }

    fn pick_branch_lit(&mut self) -> Option<Lit> {
        while let Some(v) = self.order_heap.pop(&self.activity) {
            if self.assigns[v as usize] == LBool::Undef {
                let phase = self.saved_phase[v as usize];
                return Some(Lit::from_var(v, !phase));
            }
        }
        None
    }

    fn save_model(&mut self) {
        self.model.resize(self.num_vars, false);
        for v in 0..self.num_vars {
            self.model[v] = self.assigns[v] == LBool::True;
        }
    }

    /// Solve under the given assumption literals.
    /// If `SolveStatus::Unsat`, `self.core` holds an unsatisfiable subset of `assumptions`.
    /// If `SolveStatus::Sat`, `self.model` holds a complete satisfying assignment.
    pub fn solve_with_assumptions(
        &mut self,
        assumptions: &[Lit],
        conflict_budget: Option<u64>,
    ) -> SolveStatus {
        self.stats.calls += 1;
        self.core.clear();
        self.cancel_until(0);
        if !self.ok {
            return SolveStatus::Unsat;
        }

        let mut restart_idx = 1u32;
        let mut restart_limit = luby(restart_idx) * 64;
        let mut conflicts_since_restart = 0u64;
        let mut local_conflicts = 0u64;

        loop {
            if let Some(confl) = self.propagate() {
                self.stats.conflicts += 1;
                conflicts_since_restart += 1;
                local_conflicts += 1;

                if self.decision_level() == 0 {
                    self.ok = false;
                    self.core.clear();
                    return SolveStatus::Unsat;
                }

                let (bt_level, lbd) = self.analyze(confl);
                self.cancel_until(bt_level);
                if self.learnt_buf.len() == 1 {
                    self.enqueue(self.learnt_buf[0], CLAUSE_NONE);
                } else {
                    let cref = self.add_learnt_clause(lbd);
                    let uip = self.clauses[cref as usize].lits[0];
                    self.enqueue(uip, cref);
                }
                self.decay_var_activity();
                self.decay_clause_activity();

                if let Some(budget) = conflict_budget {
                    if local_conflicts >= budget {
                        self.cancel_until(0);
                        return SolveStatus::Unknown;
                    }
                }
            } else {
                if conflict_budget.is_none() && conflicts_since_restart >= restart_limit {
                    self.cancel_until(0);
                    restart_idx += 1;
                    restart_limit = luby(restart_idx) * 64;
                    conflicts_since_restart = 0;
                    continue;
                }

                if self.learnt_count > self.max_learnts {
                    self.reduce_db();
                    self.max_learnts = (self.max_learnts * 11) / 10 + 64;
                }

                // Decide assumptions first
                let mut next_lit = None;
                while self.decision_level() < assumptions.len() {
                    let p = assumptions[self.decision_level()];
                    match self.lit_val(p) {
                        LBool::True => {
                            self.new_decision_level();
                        }
                        LBool::False => {
                            self.analyze_final(p);
                            self.cancel_until(0);
                            return SolveStatus::Unsat;
                        }
                        LBool::Undef => {
                            next_lit = Some(p);
                            break;
                        }
                    }
                }

                let dec = match next_lit {
                    Some(l) => l,
                    None => match self.pick_branch_lit() {
                        Some(l) => l,
                        None => {
                            self.save_model();
                            self.cancel_until(0);
                            return SolveStatus::Sat;
                        }
                    },
                };

                self.new_decision_level();
                self.stats.decisions += 1;
                self.enqueue(dec, CLAUSE_NONE);
            }
        }
    }
}

/// Classic Luby restart sequence (1, 1, 2, 1, 1, 2, 4, ...).
fn luby(mut x: u32) -> u64 {
    let mut size = 1u32;
    let mut seq = 0u32;
    while size < x {
        seq += 1;
        size = (size << 1) + 1;
    }
    while size != x {
        size = (size - 1) >> 1;
        seq -= 1;
        if x > size {
            x -= size;
        }
    }
    1u64 << seq
}
