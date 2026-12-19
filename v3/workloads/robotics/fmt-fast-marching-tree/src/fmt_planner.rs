use crate::cspace::{dist_6d, edge_is_free, sample_free_configs, Config6D, PlanningScene};
use rstar::{RTree, RTreeObject, AABB};
use smallvec::SmallVec;

#[link(wasm_import_module = "gc_fmt")]
extern "C" {
    fn gc_fmt_reset(n: i32, hcap: i32);
    fn gc_fmt_get_status(id: i32) -> i32;
    fn gc_fmt_get_cost(id: i32) -> f64;
    fn gc_fmt_set_open(id: i32, cost: f64, parent: i32);
    fn gc_fmt_mark_closed(id: i32);
    fn gc_fmt_pop_min() -> i32;
    fn gc_fmt_find_best_open_parent(
        ids_ptr: *const i32,
        dists_ptr: *const f64,
        cnt: i32,
        out_cost_ptr: *mut f64,
    ) -> i32;
    fn gc_fmt_extract_path(goal_id: i32, out_ptr: *mut i32, max_len: i32) -> i32;
    fn gc_fmt_digest() -> u64;
}

struct SampleEntry {
    id: usize,
    q: Config6D,
}

impl RTreeObject for SampleEntry {
    type Envelope = AABB<[f64; 6]>;

    fn envelope(&self) -> Self::Envelope {
        AABB::from_point(self.q)
    }
}

pub struct FmtResult {
    pub path: Vec<i32>,
    pub goal_cost: f64,
    pub collision_checks: u64,
    pub gc_digest: u64,
}

pub fn solve_fmt_star(scene: &PlanningScene, n_samples: usize, seed: u64) -> FmtResult {
    let samples = sample_free_configs(scene, n_samples, seed);
    let actual_n = samples.len();

    // Build 6D spatial R*-tree for O(log N) r_n-ball neighborhood extraction
    let entries: Vec<SampleEntry> = samples
        .iter()
        .enumerate()
        .map(|(id, &q)| SampleEntry { id, q })
        .collect();
    let rtree = RTree::bulk_load(entries);

    // Precompute r_n-ball neighborhoods
    let r_n = 1.45f64;
    let mut nbr_ids: Vec<Vec<i32>> = Vec::with_capacity(actual_n);
    let mut nbr_dists: Vec<Vec<f64>> = Vec::with_capacity(actual_n);

    for (i, q) in samples.iter().enumerate() {
        let mut min_p = [0.0; 6];
        let mut max_p = [0.0; 6];
        for d in 0..6 {
            min_p[d] = q[d] - r_n;
            max_p[d] = q[d] + r_n;
        }
        let query_box = AABB::from_corners(min_p, max_p);
        let mut ids = Vec::new();
        let mut dists = Vec::new();
        for cand in rtree.locate_in_envelope_intersecting(&query_box) {
            if cand.id == i {
                continue;
            }
            let dist = dist_6d(q, &cand.q);
            if dist <= r_n {
                ids.push(cand.id as i32);
                dists.push(dist);
            }
        }
        nbr_ids.push(ids);
        nbr_dists.push(dists);
    }

    unsafe {
        gc_fmt_reset(actual_n as i32, (actual_n * 2) as i32);
        // Start vertex id = 0 in V_open with cost 0.0
        gc_fmt_set_open(0, 0.0, -1);
    }

    let goal_id = 1i32;
    let mut collision_checks = 0u64;
    let mut open_new: SmallVec<[(i32, f64, i32); 64]> = SmallVec::new();

    loop {
        let z = unsafe { gc_fmt_pop_min() };
        if z < 0 || z == goal_id {
            break;
        }
        let zu = z as usize;
        if unsafe { gc_fmt_get_status(z) } == 2 {
            continue;
        }

        open_new.clear();
        for &x in &nbr_ids[zu] {
            if unsafe { gc_fmt_get_status(x) } != 0 {
                continue; // only V_unvisited
            }
            let xu = x as usize;
            let mut best_cost = 0.0f64;
            let y_min = unsafe {
                gc_fmt_find_best_open_parent(
                    nbr_ids[xu].as_ptr(),
                    nbr_dists[xu].as_ptr(),
                    nbr_ids[xu].len() as i32,
                    &mut best_cost,
                )
            };
            if y_min >= 0 {
                // Janson's key optimization: only check collision on the single best-cost edge (y_min, x)!
                if edge_is_free(scene, &samples[y_min as usize], &samples[xu], &mut collision_checks) {
                    open_new.push((x, best_cost, y_min));
                }
            }
        }

        for &(x, cost, parent) in &open_new {
            unsafe {
                gc_fmt_set_open(x, cost, parent);
            }
        }
        unsafe {
            gc_fmt_mark_closed(z);
        }
    }

    let mut path_buf = vec![0i32; actual_n];
    let plen = unsafe { gc_fmt_extract_path(goal_id, path_buf.as_mut_ptr(), actual_n as i32) } as usize;
    path_buf.truncate(plen);
    path_buf.reverse();

    let goal_cost = unsafe { gc_fmt_get_cost(goal_id) };
    let gc_digest = unsafe { gc_fmt_digest() };

    FmtResult {
        path: path_buf,
        goal_cost,
        collision_checks,
        gc_digest,
    }
}
