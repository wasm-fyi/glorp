use alloc::vec::Vec;

use crate::lit::{Lit, WcnfInstance};
use crate::sat::{SatSolver, SatStats, SolveStatus};
use crate::totalizer::IncrementalTotalizer;

/// Metadata for an active soft assumption literal (original soft selector or totalizer bound).
#[derive(Clone)]
struct SelectorEntry {
    lit: Lit,
    weight: u64,
    /// If this literal is `~o_{bound_idx}` from a totalizer `tot_id`, records `(tot_id, bound_idx)`.
    tot_ref: Option<(usize, usize)>,
}

#[derive(Default, Copy, Clone)]
pub struct Rc2Stats {
    pub cores_found: u64,
    pub total_core_lits: u64,
    pub trimmed_lits: u64,
    pub totalizers_created: u64,
    pub bound_expansions: u64,
    pub weight_splits: u64,
    pub strata_steps: u64,
    pub tot_clauses: u64,
    pub sat: SatStats,
}

pub struct Rc2Solution {
    pub satisfiable: bool,
    pub optimal_cost: u64,
    pub model: Vec<bool>,
    pub stats: Rc2Stats,
}

/// RC2 / OLL Core-Guided Weighted Partial MaxSAT Solver with:
/// - Weight stratification (descending distinct weight strata)
/// - Core trimming & bounded deletion-based core minimization
/// - Exact weight splitting for heterogeneous-weight cores
/// - Incremental lazy Totalizer cardinality networks
pub struct Rc2Solver {
    sat: SatSolver,
    orig_vars: usize,
    selectors: Vec<SelectorEntry>,
    totalizers: Vec<IncrementalTotalizer>,
    cost: u64,
    stats: Rc2Stats,
}

impl Rc2Solver {
    pub fn solve_instance(inst: &WcnfInstance) -> Rc2Solution {
        let mut solver = Self {
            sat: SatSolver::new(inst.num_vars),
            orig_vars: inst.num_vars as usize,
            selectors: Vec::new(),
            totalizers: Vec::new(),
            cost: 0,
            stats: Rc2Stats::default(),
        };
        solver.load_instance(inst);
        solver.run()
    }

    fn load_instance(&mut self, inst: &WcnfInstance) {
        // 1. Add all hard clauses
        for hc in &inst.hard_clauses {
            self.sat.add_clause(hc);
        }

        // 2. Relax soft clauses with assumption selectors
        for sc in &inst.soft_clauses {
            if sc.lits.is_empty() {
                self.cost += sc.weight;
                continue;
            }
            let sel = if sc.lits.len() == 1 {
                // Unit soft clause: use the literal directly as assumption selector
                sc.lits[0]
            } else {
                // Non-unit soft clause: introduce selector s and hard clause (C v ~s)
                let s_var = self.sat.new_var();
                let s_lit = Lit::pos(s_var);
                let mut relaxed = Vec::with_capacity(sc.lits.len() + 1);
                relaxed.extend_from_slice(&sc.lits);
                relaxed.push(s_lit.not());
                self.sat.add_clause(&relaxed);
                s_lit
            };
            self.add_or_merge_selector(sel, sc.weight, None);
        }
    }

    fn add_or_merge_selector(
        &mut self,
        lit: Lit,
        weight: u64,
        tot_ref: Option<(usize, usize)>,
    ) {
        if weight == 0 {
            return;
        }
        for entry in &mut self.selectors {
            if entry.lit == lit {
                entry.weight += weight;
                if entry.tot_ref.is_none() {
                    entry.tot_ref = tot_ref;
                }
                return;
            }
        }
        self.selectors.push(SelectorEntry {
            lit,
            weight,
            tot_ref,
        });
    }

    fn find_selector_weight(&self, lit: Lit) -> u64 {
        for e in &self.selectors {
            if e.lit == lit {
                return e.weight;
            }
        }
        0
    }

    /// Compute sorted descending distinct weight strata from active selectors.
    fn next_stratum_below(&self, current_min: u64) -> Option<u64> {
        let mut best = 0u64;
        for e in &self.selectors {
            if e.weight > 0 && e.weight < current_min && e.weight > best {
                best = e.weight;
            }
        }
        if best > 0 {
            Some(best)
        } else {
            None
        }
    }

    fn max_active_weight(&self) -> u64 {
        let mut best = 0u64;
        for e in &self.selectors {
            if e.weight > best {
                best = e.weight;
            }
        }
        best
    }

    /// Core trimming + bounded deletion-based core minimization (classic RC2 heuristics).
    fn refine_core(&mut self, core: &mut Vec<Lit>) {
        // Phase 1: Iterative core trimming (re-solve with reversed core up to 3 rounds)
        for _ in 0..3 {
            if core.len() <= 1 {
                break;
            }
            core.reverse();
            let old_len = core.len();
            if self.sat.solve_with_assumptions(core, Some(128)) == SolveStatus::Unsat
                && !self.sat.core.is_empty()
                && self.sat.core.len() < old_len
            {
                self.stats.trimmed_lits += (old_len - self.sat.core.len()) as u64;
                core.clear();
                core.extend_from_slice(&self.sat.core);
            } else {
                break;
            }
        }

        // Phase 2: Bounded deletion-based minimization for compact cores (<= 16 literals)
        if core.len() > 1 && core.len() <= 16 {
            let mut i = 0usize;
            while i < core.len() && core.len() > 1 {
                let removed = core.remove(i);
                let status = self.sat.solve_with_assumptions(core, Some(64));
                if status == SolveStatus::Unsat && !self.sat.core.is_empty() {
                    // Still UNSAT without `removed` -> keep it dropped (and adopt even smaller core)
                    let drop_gain = (core.len() + 1).saturating_sub(self.sat.core.len());
                    self.stats.trimmed_lits += drop_gain as u64;
                    if self.sat.core.len() < core.len() {
                        core.clear();
                        core.extend_from_slice(&self.sat.core);
                        i = 0;
                    }
                } else {
                    core.insert(i, removed);
                    i += 1;
                }
            }
        }
    }

    fn run(&mut self) -> Rc2Solution {
        // First check if hard clauses alone are satisfiable
        if self.sat.solve_with_assumptions(&[], None) != SolveStatus::Sat {
            self.stats.sat = self.sat.stats;
            return Rc2Solution {
                satisfiable: false,
                optimal_cost: u64::MAX,
                model: Vec::new(),
                stats: self.stats,
            };
        }

        let mut min_weight = self.max_active_weight();
        if min_weight == 0 {
            let mut model = self.sat.model.clone();
            model.truncate(self.orig_vars);
            self.stats.sat = self.sat.stats;
            return Rc2Solution {
                satisfiable: true,
                optimal_cost: self.cost,
                model,
                stats: self.stats,
            };
        }

        let mut assumptions: Vec<Lit> = Vec::new();
        let mut core_buf: Vec<Lit> = Vec::new();

        loop {
            // Collect active assumptions with weight >= min_weight
            assumptions.clear();
            for e in &self.selectors {
                if e.weight >= min_weight {
                    assumptions.push(e.lit);
                }
            }

            let status = self.sat.solve_with_assumptions(&assumptions, None);
            if status == SolveStatus::Sat {
                // Stratum solved! Descend to the next lower weight stratum if any exists.
                if let Some(next_w) = self.next_stratum_below(min_weight) {
                    min_weight = next_w;
                    self.stats.strata_steps += 1;
                    continue;
                }
                // All strata included and SAT -> provably optimal!
                let mut model = self.sat.model.clone();
                model.truncate(self.orig_vars);
                for tot in &self.totalizers {
                    self.stats.tot_clauses += tot.clauses_added;
                }
                self.stats.sat = self.sat.stats;
                return Rc2Solution {
                    satisfiable: true,
                    optimal_cost: self.cost,
                    model,
                    stats: self.stats,
                };
            }

            // UNSAT under current assumptions -> extract & refine core
            core_buf.clear();
            core_buf.extend_from_slice(&self.sat.core);
            if core_buf.is_empty() {
                // Hard clauses became UNSAT (should not happen after initial check)
                self.stats.sat = self.sat.stats;
                return Rc2Solution {
                    satisfiable: false,
                    optimal_cost: u64::MAX,
                    model: Vec::new(),
                    stats: self.stats,
                };
            }

            self.refine_core(&mut core_buf);

            // Compute minimum weight w_min across the core
            let mut w_min = u64::MAX;
            for &l in &core_buf {
                let w = self.find_selector_weight(l);
                if w > 0 && w < w_min {
                    w_min = w;
                }
            }

            self.stats.cores_found += 1;
            self.stats.total_core_lits += core_buf.len() as u64;
            self.cost += w_min;

            // Exact RC2/OLL weight splitting + lazy totalizer bound promotion
            let mut promotions: Vec<(usize, usize, u64)> = Vec::new();
            for &l in &core_buf {
                for e in &mut self.selectors {
                    if e.lit == l {
                        if e.weight > w_min {
                            self.stats.weight_splits += 1;
                        }
                        e.weight -= w_min;
                        if let Some((tot_id, bound_idx)) = e.tot_ref {
                            promotions.push((tot_id, bound_idx, w_min));
                        }
                        break;
                    }
                }
            }
            // Drop zero-weight selectors
            self.selectors.retain(|e| e.weight > 0);

            // Advance existing totalizers whose output assumption participated in this core
            for (tot_id, bound_idx, w) in promotions {
                let next_idx = bound_idx + 1;
                if next_idx < self.totalizers[tot_id].max_bound() {
                    let needed_bound = next_idx + 1;
                    if needed_bound > self.totalizers[tot_id].current_bound() {
                        self.totalizers[tot_id].increase_bound(&mut self.sat, needed_bound);
                        self.stats.bound_expansions += 1;
                    }
                    let next_out = self.totalizers[tot_id].output(next_idx);
                    self.add_or_merge_selector(next_out.not(), w, Some((tot_id, next_idx)));
                }
            }

            // Relax core:
            // - If |core| == 1: the single literal is forced false under hard clauses -> harden ~l.
            // - If |core| >= 2: build a fresh incremental Totalizer over {~l : l in core}
            //   with initial bound 2, adding assumption ~o_1 ("at most 1 falsified") with weight w_min.
            if core_buf.len() == 1 {
                self.sat.add_clause(&[core_buf[0].not()]);
            } else {
                let neg_lits: Vec<Lit> = core_buf.iter().map(|&l| l.not()).collect();
                let tot = IncrementalTotalizer::new(&mut self.sat, &neg_lits, 2);
                let out1 = tot.output(1); // sum(~core) >= 2
                let tot_id = self.totalizers.len();
                self.totalizers.push(tot);
                self.stats.totalizers_created += 1;
                self.add_or_merge_selector(out1.not(), w_min, Some((tot_id, 1)));
            }
        }
    }
}
