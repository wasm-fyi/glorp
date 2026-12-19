use crate::collision::Scene;
use crate::sampler::ProlateEllipsoidSampler;
use nalgebra::DVector;
use ordered_float::OrderedFloat;

#[link(wasm_import_module = "env")]
extern "C" {
    fn gc_rrt_init(cap: i32);
    fn gc_rrt_add_node(parent_id: i32, edge_cost: f64) -> i32;
    fn gc_rrt_node_cost(id: i32) -> f64;
    fn gc_rrt_rewire(node_id: i32, new_parent_id: i32, new_edge_cost: f64) -> i32;
    fn gc_rrt_trace_path_hash(goal_id: i32) -> i64;
}

pub struct RrtResult {
    pub best_cost: f64,
    pub c_min: f64,
    pub nodes_added: usize,
    pub rewires: usize,
    pub informed_samples: usize,
    pub path_hash: u64,
}

pub fn run_informed_rrt_star(
    scene: &Scene,
    max_iters: usize,
    steer_len: f64,
    gamma: f64,
    goal_tol: f64,
    seed: u64,
) -> RrtResult {
    unsafe { gc_rrt_init((max_iters + 16) as i32) };

    let mut states: Vec<DVector<f64>> = Vec::with_capacity(max_iters + 4);
    states.push(scene.start.clone());

    let mut sampler = ProlateEllipsoidSampler::new(&scene.start, &scene.goal, seed);
    let c_min = sampler.c_min;
    let mut best_goal_id: i32 = -1;
    let mut best_cost = f64::INFINITY;
    let mut rewires = 0usize;
    let mut informed_samples = 0usize;

    for iter in 0..max_iters {
        let q_rand = if iter % 12 == 0 {
            scene.goal.clone()
        } else if best_cost.is_finite() {
            informed_samples += 1;
            sampler.sample_informed(best_cost, &scene.lo, &scene.hi)
        } else {
            sampler.sample_uniform(&scene.lo, &scene.hi)
        };

        // Find nearest node in tree
        let mut nearest_id = 0usize;
        let mut nearest_dist = f64::INFINITY;
        for (i, s) in states.iter().enumerate() {
            let d = (s - &q_rand).norm();
            if d < nearest_dist {
                nearest_dist = d;
                nearest_id = i;
            }
        }

        let q_near = &states[nearest_id];
        let q_new = if nearest_dist > steer_len {
            q_near + (&q_rand - q_near) * (steer_len / nearest_dist)
        } else {
            q_rand
        };

        if !scene.is_segment_free(q_near, &q_new, 0.12) {
            continue;
        }

        let n_f = (states.len() + 1) as f64;
        let r_ball = (gamma * libm::pow(libm::log(n_f) / n_f, 1.0 / (scene.dim as f64)))
            .min(steer_len * 1.65)
            .max(steer_len * 0.6);

        // Gather near neighbors sorted by distance
        let mut near: Vec<(usize, f64)> = Vec::new();
        for (i, s) in states.iter().enumerate() {
            let d = (s - &q_new).norm();
            if d <= r_ball {
                near.push((i, d));
            }
        }
        near.sort_by_key(|&(_, d)| OrderedFloat(d));

        // Choose lowest-cost collision-free parent
        let mut best_parent = nearest_id;
        let mut best_edge = (q_near - &q_new).norm();
        let mut min_new_cost = unsafe { gc_rrt_node_cost(nearest_id as i32) } + best_edge;

        for &(nid, dist) in &near {
            let cand_cost = unsafe { gc_rrt_node_cost(nid as i32) } + dist;
            if cand_cost + 1e-9 < min_new_cost && scene.is_segment_free(&states[nid], &q_new, 0.12) {
                min_new_cost = cand_cost;
                best_parent = nid;
                best_edge = dist;
            }
        }

        let new_id = unsafe { gc_rrt_add_node(best_parent as i32, best_edge) };
        if new_id < 0 {
            break;
        }
        states.push(q_new.clone());

        // Rewire near neighbors through q_new in WasmGC tree
        let new_node_cost = unsafe { gc_rrt_node_cost(new_id) };
        for &(nid, dist) in &near {
            if nid == best_parent {
                continue;
            }
            let old_c = unsafe { gc_rrt_node_cost(nid as i32) };
            let via_new = new_node_cost + dist;
            if via_new + 1e-9 < old_c && scene.is_segment_free(&q_new, &states[nid], 0.12) {
                unsafe { gc_rrt_rewire(nid as i32, new_id, dist) };
                rewires += 1;
            }
        }

        // Check goal connection
        let d_goal = (&q_new - &scene.goal).norm();
        if d_goal <= goal_tol && scene.is_segment_free(&q_new, &scene.goal, 0.12) {
            let g_id = unsafe { gc_rrt_add_node(new_id, d_goal) };
            if g_id >= 0 {
                states.push(scene.goal.clone());
                let c = unsafe { gc_rrt_node_cost(g_id) };
                if c < best_cost {
                    best_cost = c;
                    best_goal_id = g_id;
                }
            }
        } else if best_goal_id >= 0 {
            // Re-read best goal cost in case rewiring lowered an ancestor!
            best_cost = unsafe { gc_rrt_node_cost(best_goal_id) };
        }
    }

    let path_hash = unsafe { gc_rrt_trace_path_hash(best_goal_id) } as u64;
    RrtResult {
        best_cost: if best_cost.is_finite() { best_cost } else { 9999.0 },
        c_min,
        nodes_added: states.len(),
        rewires,
        informed_samples,
        path_hash,
    }
}
