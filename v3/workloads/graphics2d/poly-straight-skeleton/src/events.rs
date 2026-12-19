use crate::geometry::{
    filter_split_candidates_4_simd, intersect_adjacent_bisectors,
    intersect_reflex_with_opposite_edge, point_on_active_edge_at_time,
};
use crate::lav::Slav;
use glam::DVec2;
use ordered_float::OrderedFloat;
use std::cmp::{Ordering, Reverse};
use std::collections::BinaryHeap;

#[derive(Clone, Debug)]
pub enum EventKind {
    /// Two adjacent active vertices `(va, vb)` collide as the edge between them shrinks to 0.
    Edge { va: usize, vb: usize },
    /// Reflex vertex `reflex_v` collides with non-adjacent opposite wavefront edge `opp_edge`
    /// currently spanned by active vertices `(opp_va -> opp_vb)`.
    Split {
        reflex_v: usize,
        opp_edge: usize,
        opp_va: usize,
        opp_vb: usize,
    },
}

#[derive(Clone, Debug)]
pub struct WavefrontEvent {
    pub time: OrderedFloat<f64>,
    pub pos: DVec2,
    pub kind: EventKind,
}

impl WavefrontEvent {
    fn tie_key(&self) -> (u8, usize, usize) {
        match self.kind {
            EventKind::Edge { va, vb } => (0, va, vb),
            EventKind::Split {
                reflex_v, opp_edge, ..
            } => (1, reflex_v, opp_edge),
        }
    }
}

impl PartialEq for WavefrontEvent {
    fn eq(&self, other: &Self) -> bool {
        self.time == other.time && self.tie_key() == other.tie_key()
    }
}

impl Eq for WavefrontEvent {}

impl PartialOrd for WavefrontEvent {
    fn partial_cmp(&self, other: &Self) -> Option<Ordering> {
        Some(self.cmp(other))
    }
}

impl Ord for WavefrontEvent {
    fn cmp(&self, other: &Self) -> Ordering {
        self.time
            .cmp(&other.time)
            .then_with(|| self.tie_key().cmp(&other.tie_key()))
    }
}

pub type EventQueue = BinaryHeap<Reverse<WavefrontEvent>>;

/// Computes and enqueues the edge collapse event for the active edge `(va -> vb)`.
pub fn enqueue_edge_event(slav: &Slav, queue: &mut EventQueue, va: usize, min_time: f64) {
    let a = &slav.vertices[va];
    if a.processed {
        return;
    }
    let vb = a.next;
    let b = &slav.vertices[vb];
    if b.processed || va == vb {
        return;
    }
    let e_mid = &slav.edges[a.edge_out];
    if let Some((t, pos)) = intersect_adjacent_bisectors(&a.bisector, &b.bisector, e_mid, min_time)
    {
        if t.is_finite() && t >= min_time - 1e-6 && t < 1e6 {
            queue.push(Reverse(WavefrontEvent {
                time: OrderedFloat(t.max(min_time)),
                pos,
                kind: EventKind::Edge { va, vb },
            }));
        }
    }
}

/// Computes and enqueues both adjacent edge events and all geometrically valid split events
/// (accelerated by Wasm 3.0 `relaxed-simd` 4-wide opposite-edge pruning) for vertex `v_id`.
pub fn enqueue_events_for_vertex(
    slav: &Slav,
    queue: &mut EventQueue,
    v_id: usize,
    min_time: f64,
) {
    let v = &slav.vertices[v_id];
    if v.processed {
        return;
    }

    // 1. Edge events with prev and next neighbors
    enqueue_edge_event(slav, queue, v.prev, min_time);
    enqueue_edge_event(slav, queue, v_id, min_time);

    // 2. Split events only arise from reflex vertices
    if !v.is_reflex {
        return;
    }

    let t0 = min_time.max(v.birth_time);
    let p0 = v.bisector.at_time(t0);
    let px = p0.x as f32;
    let py = p0.y as f32;
    let vx = v.bisector.velocity.x as f32;
    let vy = v.bisector.velocity.y as f32;
    let t0_f32 = t0 as f32;

    // Collect non-adjacent active candidate edges `(opp_va, opp_vb, opp_edge)`
    let mut candidates: Vec<(usize, usize, usize)> = Vec::new();
    for u in &slav.vertices {
        if u.processed {
            continue;
        }
        let w_id = u.next;
        if w_id == u.id || slav.vertices[w_id].processed {
            continue;
        }
        // Must not be incident to `v_id` or share `v`'s own edges
        if u.id == v_id
            || w_id == v_id
            || u.edge_out == v.edge_in
            || u.edge_out == v.edge_out
        {
            continue;
        }
        candidates.push((u.id, w_id, u.edge_out));
    }

    // 4-wide Wasm 3.0 relaxed-simd candidate culling, followed by exact f64 intersection
    let mut idx = 0usize;
    while idx < candidates.len() {
        let batch_end = (idx + 4).min(candidates.len());
        let mut nx = [0.0f32; 4];
        let mut ny = [0.0f32; 4];
        let mut d0 = [0.0f32; 4];
        let mut wt = [0.0f32; 4];
        for k in 0..(batch_end - idx) {
            let e = &slav.edges[candidates[idx + k].2];
            nx[k] = e.normal.x as f32;
            ny[k] = e.normal.y as f32;
            d0[k] = e.dist0 as f32;
            wt[k] = e.weight as f32;
        }
        let mask = filter_split_candidates_4_simd(px, py, vx, vy, t0_f32, nx, ny, d0, wt);
        for k in 0..(batch_end - idx) {
            if (mask & (1u32 << k)) == 0 {
                continue;
            }
            let (opp_va, opp_vb, opp_edge_id) = candidates[idx + k];
            let opp_edge = &slav.edges[opp_edge_id];
            if let Some((t, pos)) =
                intersect_reflex_with_opposite_edge(&v.bisector, opp_edge, min_time)
            {
                if t.is_finite()
                    && t >= min_time - 1e-6
                    && t < 1e6
                    && point_on_active_edge_at_time(
                        pos,
                        &slav.vertices[opp_va].bisector,
                        &slav.vertices[opp_vb].bisector,
                        opp_edge,
                        t,
                    )
                {
                    queue.push(Reverse(WavefrontEvent {
                        time: OrderedFloat(t.max(min_time)),
                        pos,
                        kind: EventKind::Split {
                            reflex_v: v_id,
                            opp_edge: opp_edge_id,
                            opp_va,
                            opp_vb,
                        },
                    }));
                }
            }
        }
        idx = batch_end;
    }
}
