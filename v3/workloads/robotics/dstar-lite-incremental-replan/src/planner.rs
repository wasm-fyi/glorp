use crate::env_sim::{step_dynamic_obstacles, DynamicScenario, GRID_CELLS, GRID_H, GRID_W};
use smallvec::SmallVec;

pub const INF_COST: i32 = 1_000_000_000;
const CARD_COST: i32 = 1000;
const DIAG_COST: i32 = 1414;

#[link(wasm_import_module = "gc_dstar")]
extern "C" {
    fn gc_dstar_reset(ncells: i32, w: i32, hcap: i32);
    fn gc_dstar_heur(a: i32, b: i32) -> i32;
    fn gc_dstar_get_g(cid: i32) -> i32;
    fn gc_dstar_set_g(cid: i32, v: i32);
    fn gc_dstar_get_rhs(cid: i32) -> i32;
    fn gc_dstar_set_rhs(cid: i32, v: i32);
    fn gc_pq_remove(cid: i32);
    fn gc_pq_upsert(cid: i32, k1: i32, k2: i32);
    fn gc_pq_top_key(out_ptr: *mut i32) -> i32;
    fn gc_pq_pop(out_ptr: *mut i32) -> i32;
    fn gc_dstar_digest() -> u64;
}

#[derive(Clone, Copy, PartialEq, Eq)]
struct Key(i32, i32);

impl Key {
    #[inline]
    fn less(self, other: Self) -> bool {
        self.0 < other.0 || (self.0 == other.0 && self.1 < other.1)
    }
}

#[inline]
fn neighbors8(cell: usize) -> SmallVec<[(usize, i32); 8]> {
    let x = (cell % GRID_W) as i32;
    let y = (cell / GRID_W) as i32;
    let mut out = SmallVec::new();
    const DIRS: [(i32, i32, i32); 8] = [
        (1, 0, CARD_COST),
        (-1, 0, CARD_COST),
        (0, 1, CARD_COST),
        (0, -1, CARD_COST),
        (1, 1, DIAG_COST),
        (1, -1, DIAG_COST),
        (-1, 1, DIAG_COST),
        (-1, -1, DIAG_COST),
    ];
    for (dx, dy, c) in DIRS {
        let nx = x + dx;
        let ny = y + dy;
        if nx >= 0 && nx < GRID_W as i32 && ny >= 0 && ny < GRID_H as i32 {
            out.push(((ny as usize) * GRID_W + (nx as usize), c));
        }
    }
    out
}

#[inline]
fn edge_cost(known_occ: &[u8], u: usize, v: usize, base: i32) -> i32 {
    if known_occ[u] != 0 || known_occ[v] != 0 {
        return INF_COST;
    }
    // Prevent corner cutting on diagonal moves
    let ux = u % GRID_W;
    let uy = u / GRID_W;
    let vx = v % GRID_W;
    let vy = v / GRID_W;
    if ux != vx && uy != vy {
        if known_occ[uy * GRID_W + vx] != 0 || known_occ[vy * GRID_W + ux] != 0 {
            return INF_COST;
        }
    }
    base
}

#[inline]
fn calculate_key(s: usize, s_start: usize, k_m: i32) -> Key {
    let g = unsafe { gc_dstar_get_g(s as i32) };
    let rhs = unsafe { gc_dstar_get_rhs(s as i32) };
    let m = g.min(rhs);
    if m >= INF_COST {
        return Key(INF_COST, INF_COST);
    }
    let h = unsafe { gc_dstar_heur(s_start as i32, s as i32) };
    Key(m.saturating_add(h).saturating_add(k_m), m)
}

fn update_vertex(u: usize, s_goal: usize, s_start: usize, k_m: i32, known_occ: &[u8]) {
    unsafe {
        if u != s_goal {
            let mut best = INF_COST;
            for (v, base) in neighbors8(u) {
                let c = edge_cost(known_occ, u, v, base);
                if c < INF_COST {
                    let gv = gc_dstar_get_g(v as i32);
                    if gv < INF_COST {
                        best = best.min(c + gv);
                    }
                }
            }
            gc_dstar_set_rhs(u as i32, best);
        }
        let g = gc_dstar_get_g(u as i32);
        let rhs = gc_dstar_get_rhs(u as i32);
        if g != rhs {
            let k = calculate_key(u, s_start, k_m);
            gc_pq_upsert(u as i32, k.0, k.1);
        } else {
            gc_pq_remove(u as i32);
        }
    }
}

fn compute_shortest_path(s_start: usize, s_goal: usize, k_m: i32, known_occ: &[u8]) -> u64 {
    let mut expanded = 0u64;
    let mut top_buf = [0i32; 2];

    unsafe {
        while gc_pq_top_key(top_buf.as_mut_ptr()) != 0 {
            let k_old = Key(top_buf[0], top_buf[1]);
            let k_start = calculate_key(s_start, s_start, k_m);
            let g_start = gc_dstar_get_g(s_start as i32);
            let rhs_start = gc_dstar_get_rhs(s_start as i32);

            if !k_old.less(k_start) && rhs_start == g_start {
                break;
            }
            if expanded > 24_000 {
                break;
            }

            let u_i32 = gc_pq_pop(top_buf.as_mut_ptr());
            if u_i32 < 0 {
                break;
            }
            let u = u_i32 as usize;
            expanded += 1;

            let k_old = Key(top_buf[0], top_buf[1]);
            let k_new = calculate_key(u, s_start, k_m);

            if k_old.less(k_new) {
                gc_pq_upsert(u_i32, k_new.0, k_new.1);
            } else {
                let g_u = gc_dstar_get_g(u_i32);
                let rhs_u = gc_dstar_get_rhs(u_i32);
                if g_u > rhs_u {
                    gc_dstar_set_g(u_i32, rhs_u);
                    for (pred, _) in neighbors8(u) {
                        update_vertex(pred, s_goal, s_start, k_m, known_occ);
                    }
                } else {
                    gc_dstar_set_g(u_i32, INF_COST);
                    update_vertex(u, s_goal, s_start, k_m, known_occ);
                    for (pred, _) in neighbors8(u) {
                        update_vertex(pred, s_goal, s_start, k_m, known_occ);
                    }
                }
            }
        }
    }
    expanded
}

pub fn run_dstar_scenario(mut scen: DynamicScenario) -> (Vec<u32>, u64, u64) {
    unsafe {
        gc_dstar_reset(GRID_CELLS as i32, GRID_W as i32, 32768);
        gc_dstar_set_rhs(scen.goal as i32, 0);
        let k0 = calculate_key(scen.goal, scen.start, 0);
        gc_pq_upsert(scen.goal as i32, k0.0, k0.1);
    }

    let mut known_occ = scen.static_map.clone();
    let mut s_start = scen.start;
    let mut s_last = scen.start;
    let mut k_m = 0i32;

    let mut total_expansions = compute_shortest_path(s_start, scen.goal, k_m, &known_occ);
    let mut robot_trace = vec![s_start as u32];

    for tick in 0..220 {
        if s_start == scen.goal {
            break;
        }
        step_dynamic_obstacles(&mut scen, tick);

        // Sensor sweep within Manhattan/Euclidean radius 7 around robot
        let rx = (s_start % GRID_W) as i32;
        let ry = (s_start / GRID_W) as i32;
        let mut changed_cells: SmallVec<[usize; 64]> = SmallVec::new();

        for dy in -6..=6 {
            let ny = ry + dy;
            if ny < 0 || ny >= GRID_H as i32 {
                continue;
            }
            for dx in -6..=6 {
                let nx = rx + dx;
                if nx < 0 || nx >= GRID_W as i32 || dx * dx + dy * dy > 42 {
                    continue;
                }
                let cell = (ny as usize) * GRID_W + (nx as usize);
                if cell == s_start || cell == scen.goal {
                    continue;
                }
                if known_occ[cell] != scen.true_map[cell] {
                    known_occ[cell] = scen.true_map[cell];
                    changed_cells.push(cell);
                }
            }
        }

        if !changed_cells.is_empty() {
            k_m = k_m.saturating_add(unsafe { gc_dstar_heur(s_last as i32, s_start as i32) });
            s_last = s_start;
            for &cell in &changed_cells {
                update_vertex(cell, scen.goal, s_start, k_m, &known_occ);
                for (nb, _) in neighbors8(cell) {
                    update_vertex(nb, scen.goal, s_start, k_m, &known_occ);
                }
            }
            total_expansions += compute_shortest_path(s_start, scen.goal, k_m, &known_occ);
        }

        // Move one step along best gradient neighbor
        let mut best_next = s_start;
        let mut best_cost = INF_COST;
        for (nb, base) in neighbors8(s_start) {
            let c = edge_cost(&known_occ, s_start, nb, base);
            if c < INF_COST {
                let g_nb = unsafe { gc_dstar_get_g(nb as i32) };
                if g_nb < INF_COST {
                    let tot = c + g_nb;
                    if tot < best_cost {
                        best_cost = tot;
                        best_next = nb;
                    }
                }
            }
        }
        if best_next == s_start {
            // Recompute if temporarily trapped
            total_expansions += compute_shortest_path(s_start, scen.goal, k_m, &known_occ);
        } else {
            s_start = best_next;
            robot_trace.push(s_start as u32);
        }
    }

    let gc_h = unsafe { gc_dstar_digest() };
    (robot_trace, total_expansions, gc_h)
}
