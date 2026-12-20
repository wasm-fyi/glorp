use crate::board::{CellState, GRID_N, NUM_CELLS, NUM_SHIPS, SHIP_LENS};

pub struct BayesianHeatmap {
    pub weights: [u64; NUM_CELLS],
    pub total_configs: u64,
    pub active_hits: usize,
}

impl BayesianHeatmap {
    pub fn compute(view: &[CellState; NUM_CELLS], alive_ships: &[bool; NUM_SHIPS]) -> Self {
        let mut weights = [0u64; NUM_CELLS];
        let mut active_hits = 0usize;
        let mut min_alive_len = 10usize;

        for i in 0..NUM_CELLS {
            if view[i] == CellState::Hit {
                active_hits += 1;
            }
        }
        for s in 0..NUM_SHIPS {
            if alive_ships[s] && (SHIP_LENS[s] as usize) < min_alive_len {
                min_alive_len = SHIP_LENS[s] as usize;
            }
        }
        if min_alive_len > 5 {
            min_alive_len = 2;
        }

        let mut total_configs = 0u64;

        // Enumerate all valid horizontal & vertical placements for each surviving ship
        for s in 0..NUM_SHIPS {
            if !alive_ships[s] {
                continue;
            }
            let len = SHIP_LENS[s] as usize;

            // Horizontal placements
            for r in 0..GRID_N {
                for c in 0..=(GRID_N - len) {
                    let mut valid = true;
                    let mut hit_overlap = 0u32;
                    for k in 0..len {
                        let st = view[r * GRID_N + c + k];
                        if st == CellState::Miss || st == CellState::Sunk {
                            valid = false;
                            break;
                        }
                        if st == CellState::Hit {
                            hit_overlap += 1;
                        }
                    }
                    if !valid {
                        continue;
                    }
                    total_configs += 1;
                    // Bayesian posterior likelihood:
                    // If active hits exist, placements explaining hit clusters get exponential weight.
                    let w: u64 = if active_hits == 0 {
                        1
                    } else if hit_overlap == 0 {
                        // Keep tiny prior weight in case multiple disjoint ships touch, but strongly focus on hit clusters
                        1
                    } else {
                        1u64 << (6 * hit_overlap.min(5))
                    };
                    for k in 0..len {
                        let idx = r * GRID_N + c + k;
                        if view[idx] == CellState::Unknown {
                            weights[idx] += w;
                        }
                    }
                }
            }

            // Vertical placements
            for r in 0..=(GRID_N - len) {
                for c in 0..GRID_N {
                    let mut valid = true;
                    let mut hit_overlap = 0u32;
                    for k in 0..len {
                        let st = view[(r + k) * GRID_N + c];
                        if st == CellState::Miss || st == CellState::Sunk {
                            valid = false;
                            break;
                        }
                        if st == CellState::Hit {
                            hit_overlap += 1;
                        }
                    }
                    if !valid {
                        continue;
                    }
                    total_configs += 1;
                    let w: u64 = if active_hits == 0 {
                        1
                    } else if hit_overlap == 0 {
                        1
                    } else {
                        1u64 << (6 * hit_overlap.min(5))
                    };
                    for k in 0..len {
                        let idx = (r + k) * GRID_N + c;
                        if view[idx] == CellState::Unknown {
                            weights[idx] += w;
                        }
                    }
                }
            }
        }

        // Target-mode directional synergy: boost unknown cells adjacent to collinear hits
        if active_hits > 0 {
            for r in 0..GRID_N {
                for c in 0..GRID_N {
                    let idx = r * GRID_N + c;
                    if view[idx] != CellState::Unknown || weights[idx] == 0 {
                        continue;
                    }
                    let mut adj_hits = 0u64;
                    let mut line_hits = 0u64;
                    if r > 0 && view[(r - 1) * GRID_N + c] == CellState::Hit {
                        adj_hits += 1;
                        if r > 1 && view[(r - 2) * GRID_N + c] == CellState::Hit {
                            line_hits += 1;
                        }
                    }
                    if r + 1 < GRID_N && view[(r + 1) * GRID_N + c] == CellState::Hit {
                        adj_hits += 1;
                        if r + 2 < GRID_N && view[(r + 2) * GRID_N + c] == CellState::Hit {
                            line_hits += 1;
                        }
                    }
                    if c > 0 && view[r * GRID_N + c - 1] == CellState::Hit {
                        adj_hits += 1;
                        if c > 1 && view[r * GRID_N + c - 2] == CellState::Hit {
                            line_hits += 1;
                        }
                    }
                    if c + 1 < GRID_N && view[r * GRID_N + c + 1] == CellState::Hit {
                        adj_hits += 1;
                        if c + 2 < GRID_N && view[r * GRID_N + c + 2] == CellState::Hit {
                            line_hits += 1;
                        }
                    }
                    if line_hits > 0 {
                        weights[idx] = weights[idx].saturating_mul(4);
                    } else if adj_hits > 0 {
                        weights[idx] = weights[idx].saturating_mul(2);
                    }
                }
            }
        } else {
            // Hunt-mode checkerboard parity mask for min_alive_len:
            // Pick the parity residue class mod min_alive_len with highest posterior mass,
            // and apply a 2x parity preference over off-parity cells (fallback preserved if depleted).
            let mut best_phase = 0usize;
            let mut best_phase_sum = 0u64;
            for phase in 0..min_alive_len {
                let mut s = 0u64;
                for r in 0..GRID_N {
                    for c in 0..GRID_N {
                        let idx = r * GRID_N + c;
                        if view[idx] == CellState::Unknown && ((r + c) % min_alive_len == phase) {
                            s += weights[idx];
                        }
                    }
                }
                if s > best_phase_sum {
                    best_phase_sum = s;
                    best_phase = phase;
                }
            }
            if best_phase_sum > 0 {
                for r in 0..GRID_N {
                    for c in 0..GRID_N {
                        let idx = r * GRID_N + c;
                        if view[idx] == CellState::Unknown && ((r + c) % min_alive_len == best_phase) {
                            weights[idx] = weights[idx].saturating_mul(3) + 1;
                        }
                    }
                }
            }
        }

        Self {
            weights,
            total_configs,
            active_hits,
        }
    }

    pub fn select_salvo(&self, view: &[CellState; NUM_CELLS], salvo_k: usize, out: &mut [usize; NUM_SHIPS]) -> usize {
        let mut used = [false; NUM_CELLS];
        let mut count = 0usize;

        while count < salvo_k {
            let mut best_cell = NUM_CELLS;
            let mut best_w = 0u64;
            for i in 0..NUM_CELLS {
                if view[i] == CellState::Unknown && !used[i] {
                    let w = self.weights[i];
                    if w > best_w || best_cell == NUM_CELLS {
                        best_w = w;
                        best_cell = i;
                    }
                }
            }
            if best_cell == NUM_CELLS {
                break;
            }
            used[best_cell] = true;
            out[count] = best_cell;
            count += 1;
        }
        count
    }
}
