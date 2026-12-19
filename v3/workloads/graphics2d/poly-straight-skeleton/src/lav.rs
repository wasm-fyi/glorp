use crate::geometry::{compute_vertex_bisector, BisectorRay, OriginalEdge};
use glam::DVec2;
use smallvec::SmallVec;

/// Arena-allocated node in a circular List of Active Vertices (LAV).
#[derive(Clone, Debug)]
pub struct LavVertex {
    pub id: usize,
    pub birth_time: f64,
    pub prev: usize,
    pub next: usize,
    pub edge_in: usize,
    pub edge_out: usize,
    pub bisector: BisectorRay,
    pub is_reflex: bool,
    pub processed: bool,
    pub lav_id: usize,
    pub skel_node: usize,
}

/// Set of Circular Lists of Active Vertices (SLAV) tracking all active wavefront polygons
/// (outer boundary rings, inner hole rings, and dynamically split sub-polygons).
pub struct Slav {
    pub edges: Vec<OriginalEdge>,
    pub vertices: Vec<LavVertex>,
    pub next_lav_id: usize,
}

impl Slav {
    pub fn new() -> Self {
        Self {
            edges: Vec::new(),
            vertices: Vec::new(),
            next_lav_id: 0,
        }
    }

    /// Adds a closed polygon ring (CCW for outer boundary, CW for inner hole)
    /// with per-edge inward offset weights, returning the new LAV's vertex IDs.
    pub fn add_ring(
        &mut self,
        pts: &[DVec2],
        weights: &[f64],
        skel_nodes: &[usize],
    ) -> SmallVec<[usize; 16]> {
        let n = pts.len();
        let lav_id = self.next_lav_id;
        self.next_lav_id += 1;

        let edge_base = self.edges.len();
        for i in 0..n {
            let p0 = pts[i];
            let p1 = pts[(i + 1) % n];
            let w = weights.get(i).copied().unwrap_or(1.0);
            self.edges.push(OriginalEdge::new(p0, p1, w));
        }

        let vert_base = self.vertices.len();
        let mut ring_ids = SmallVec::with_capacity(n);
        for i in 0..n {
            let e_in = edge_base + ((i + n - 1) % n);
            let e_out = edge_base + i;
            let (bisector, is_reflex) =
                compute_vertex_bisector(pts[i], 0.0, &self.edges[e_in], &self.edges[e_out]);
            let vid = vert_base + i;
            self.vertices.push(LavVertex {
                id: vid,
                birth_time: 0.0,
                prev: vert_base + ((i + n - 1) % n),
                next: vert_base + ((i + 1) % n),
                edge_in: e_in,
                edge_out: e_out,
                bisector,
                is_reflex,
                processed: false,
                lav_id,
                skel_node: skel_nodes[i],
            });
            ring_ids.push(vid);
        }
        ring_ids
    }

    /// Allocates a new active LAV vertex after an edge or split event.
    pub fn push_vertex(
        &mut self,
        pos: DVec2,
        birth_time: f64,
        prev: usize,
        next: usize,
        edge_in: usize,
        edge_out: usize,
        lav_id: usize,
        skel_node: usize,
    ) -> usize {
        let id = self.vertices.len();
        let (bisector, is_reflex) = compute_vertex_bisector(
            pos,
            birth_time,
            &self.edges[edge_in],
            &self.edges[edge_out],
        );
        self.vertices.push(LavVertex {
            id,
            birth_time,
            prev,
            next,
            edge_in,
            edge_out,
            bisector,
            is_reflex,
            processed: false,
            lav_id,
            skel_node,
        });
        id
    }

    /// Walks the circular LAV containing `start` and re-labels every vertex with `new_lav_id`,
    /// returning the ring's active vertex count (bounded to prevent any cycle hang).
    pub fn relabel_lav(&mut self, start: usize, new_lav_id: usize) -> usize {
        let max_steps = self.vertices.len() + 2;
        let mut cur = start;
        let mut count = 0usize;
        loop {
            self.vertices[cur].lav_id = new_lav_id;
            count += 1;
            cur = self.vertices[cur].next;
            if cur == start || count >= max_steps {
                break;
            }
        }
        count
    }

    /// Returns the number of vertices currently in the circular ring containing `start`.
    pub fn ring_len(&self, start: usize) -> usize {
        if self.vertices[start].processed {
            return 0;
        }
        let max_steps = self.vertices.len() + 2;
        let mut cur = start;
        let mut count = 0usize;
        loop {
            count += 1;
            cur = self.vertices[cur].next;
            if cur == start || count >= max_steps {
                break;
            }
        }
        count
    }
}
