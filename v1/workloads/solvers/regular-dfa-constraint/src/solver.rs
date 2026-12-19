use alloc::vec::Vec;

use crate::dfa::Dfa;
use crate::layered_graph::{GraphCheckpoint, LayeredDfaGraph};

pub struct CardinalityBound {
    pub sym: usize,
    pub min_count: usize,
    pub max_count: usize,
}

pub struct CspProblem {
    pub seq_len: usize,
    pub sigma: usize,
    pub init_domains: Vec<u32>,
    pub dfas: Vec<Dfa>,
    pub card_bounds: Vec<CardinalityBound>,
    /// Optional linear preference penalty cost[pos * sigma + val]
    pub pref_costs: Vec<u32>,
    pub max_solutions: usize,
    pub optimize_cost: bool,
}

#[derive(Default)]
pub struct SolveStats {
    pub nodes: u64,
    pub backtracks: u64,
    pub arc_prunings: u64,
    pub gcc_prunings: u64,
    pub solutions_found: u64,
    pub best_cost: u64,
    pub first_solution: Vec<u8>,
    pub best_solution: Vec<u8>,
}

struct DepthFrame {
    domains: Vec<u32>,
    graphs: Vec<GraphCheckpoint>,
}

struct SolverState<'a> {
    prob: &'a CspProblem,
    graphs: Vec<LayeredDfaGraph>,
    domains: Vec<u32>,
    frames: Vec<DepthFrame>,
    kill_fwd: Vec<(usize, usize)>,
    kill_bwd: Vec<(usize, usize)>,
    stats: SolveStats,
    stop: bool,
}

impl<'a> SolverState<'a> {
    fn propagate_all(&mut self) -> bool {
        loop {
            let mut changed = false;

            // 1. Pesant Regular DFA layered arc propagation for every DFA constraint
            for (g_idx, g) in self.graphs.iter_mut().enumerate() {
                match g.propagate(
                    &self.prob.dfas[g_idx],
                    &mut self.domains,
                    &mut self.kill_fwd,
                    &mut self.kill_bwd,
                ) {
                    Ok(pruned) => {
                        if pruned > 0 {
                            self.stats.arc_prunings += pruned as u64;
                            changed = true;
                        }
                    }
                    Err(()) => return false,
                }
            }

            // 2. Global cardinality bound propagation across sequence
            for cb in &self.prob.card_bounds {
                let bit = 1u32 << cb.sym;
                let mut fixed_cnt = 0usize;
                let mut possible_cnt = 0usize;
                for &d in &self.domains {
                    if (d & bit) != 0 {
                        possible_cnt += 1;
                        if d == bit {
                            fixed_cnt += 1;
                        }
                    }
                }
                if fixed_cnt > cb.max_count || possible_cnt < cb.min_count {
                    return false;
                }
                if fixed_cnt == cb.max_count && possible_cnt > fixed_cnt {
                    for d in self.domains.iter_mut() {
                        if *d != bit && (*d & bit) != 0 {
                            *d &= !bit;
                            if *d == 0 {
                                return false;
                            }
                            self.stats.gcc_prunings += 1;
                            changed = true;
                        }
                    }
                } else if possible_cnt == cb.min_count && fixed_cnt < possible_cnt {
                    for d in self.domains.iter_mut() {
                        if *d != bit && (*d & bit) != 0 {
                            *d = bit;
                            self.stats.gcc_prunings += 1;
                            changed = true;
                        }
                    }
                }
            }

            if !changed {
                break;
            }
        }
        true
    }

    fn current_lower_bound(&self) -> u64 {
        if !self.prob.optimize_cost {
            return 0;
        }
        let mut lb = 0u64;
        for i in 0..self.prob.seq_len {
            let d = self.domains[i];
            let mut min_c = u32::MAX;
            for v in 0..self.prob.sigma {
                if (d & (1u32 << v)) != 0 {
                    let c = self.prob.pref_costs[i * self.prob.sigma + v];
                    if c < min_c {
                        min_c = c;
                    }
                }
            }
            lb += min_c as u64;
        }
        lb
    }

    fn search(&mut self, depth: usize) {
        if self.stop {
            return;
        }
        self.stats.nodes += 1;

        if !self.propagate_all() {
            self.stats.backtracks += 1;
            return;
        }

        if self.prob.optimize_cost && self.stats.solutions_found > 0 {
            if self.current_lower_bound() >= self.stats.best_cost {
                self.stats.backtracks += 1;
                return;
            }
        }

        // MRV variable selection: smallest domain with size > 1
        let mut best_var: Option<usize> = None;
        let mut best_sz = u32::MAX;
        for (i, &d) in self.domains.iter().enumerate() {
            let sz = d.count_ones();
            if sz > 1 && sz < best_sz {
                best_sz = sz;
                best_var = Some(i);
                if sz == 2 {
                    break;
                }
            }
        }

        let var = match best_var {
            Some(v) => v,
            None => {
                // Ground assignment found
                let mut sol = Vec::with_capacity(self.prob.seq_len);
                let mut cost = 0u64;
                for i in 0..self.prob.seq_len {
                    let val = self.domains[i].trailing_zeros() as u8;
                    sol.push(val);
                    if self.prob.optimize_cost {
                        cost += self.prob.pref_costs[i * self.prob.sigma + val as usize] as u64;
                    }
                }
                self.stats.solutions_found += 1;
                if self.stats.first_solution.is_empty() {
                    self.stats.first_solution = sol.clone();
                }
                if !self.prob.optimize_cost || cost < self.stats.best_cost || self.stats.solutions_found == 1 {
                    self.stats.best_cost = cost;
                    self.stats.best_solution = sol;
                }
                if self.prob.max_solutions > 0 && self.stats.solutions_found as usize >= self.prob.max_solutions {
                    self.stop = true;
                }
                return;
            }
        };

        let dom = self.domains[var];
        let mut vals: [(u32, usize); 8] = [(0, 0); 8];
        let mut nvals = 0usize;
        for v in 0..self.prob.sigma {
            if (dom & (1u32 << v)) != 0 {
                let c = if self.prob.optimize_cost {
                    self.prob.pref_costs[var * self.prob.sigma + v]
                } else {
                    0
                };
                vals[nvals] = (c, v);
                nvals += 1;
            }
        }
        if self.prob.optimize_cost && nvals > 1 {
            vals[..nvals].sort_by_key(|x| x.0);
        }

        self.frames[depth].domains.copy_from_slice(&self.domains);
        for (g_idx, g) in self.graphs.iter().enumerate() {
            g.save_into(&mut self.frames[depth].graphs[g_idx]);
        }

        for k in 0..nvals {
            if self.stop {
                break;
            }
            let v = vals[k].1;
            self.domains.copy_from_slice(&self.frames[depth].domains);
            for (g_idx, g) in self.graphs.iter_mut().enumerate() {
                g.restore(&self.frames[depth].graphs[g_idx]);
            }
            self.domains[var] = 1u32 << v;
            self.search(depth + 1);
        }
    }
}

pub fn solve_csp(prob: &CspProblem) -> SolveStats {
    let mut graphs = Vec::with_capacity(prob.dfas.len());
    for dfa in &prob.dfas {
        match LayeredDfaGraph::build(dfa, &prob.init_domains) {
            Some(g) => graphs.push(g),
            None => return SolveStats::default(),
        }
    }

    let mut frames = Vec::with_capacity(prob.seq_len + 1);
    for _ in 0..=prob.seq_len {
        frames.push(DepthFrame {
            domains: prob.init_domains.clone(),
            graphs: graphs.iter().map(|g| g.new_checkpoint()).collect(),
        });
    }

    let mut state = SolverState {
        prob,
        graphs,
        domains: prob.init_domains.clone(),
        frames,
        kill_fwd: Vec::with_capacity(64),
        kill_bwd: Vec::with_capacity(64),
        stats: SolveStats {
            best_cost: u64::MAX,
            ..SolveStats::default()
        },
        stop: false,
    };
    state.search(0);
    state.stats
}

pub fn verify_solution(prob: &CspProblem, sol: &[u8]) -> bool {
    if sol.len() != prob.seq_len {
        return false;
    }
    for (i, &v) in sol.iter().enumerate() {
        if (v as usize) >= prob.sigma {
            return false;
        }
        if (prob.init_domains[i] & (1u32 << v)) == 0 {
            return false;
        }
    }
    for dfa in &prob.dfas {
        if !dfa.accepts(sol) {
            return false;
        }
    }
    for cb in &prob.card_bounds {
        let cnt = sol.iter().filter(|&&v| v as usize == cb.sym).count();
        if cnt < cb.min_count || cnt > cb.max_count {
            return false;
        }
    }
    true
}
