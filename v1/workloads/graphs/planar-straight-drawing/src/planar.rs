use alloc::vec;
use alloc::vec::Vec;
use smallvec::SmallVec;

#[derive(Clone)]
pub struct PlanarTriangulation {
    pub n: usize,
    pub v1: usize,
    pub v2: usize,
    pub vn: usize,
    /// Counter-clockwise cyclic adjacency list around each vertex.
    pub adj: Vec<SmallVec<[u16; 12]>>,
}

impl PlanarTriangulation {
    pub fn edge_count(&self) -> usize {
        let sum: usize = self.adj.iter().map(|a| a.len()).sum();
        sum / 2
    }

    pub fn has_edge(&self, u: usize, v: usize) -> bool {
        self.adj[u].iter().any(|&x| x as usize == v)
    }

    /// Insert `new_v` right after `after_v` in cyclic CCW `adj[u]`.
    pub fn insert_after(&mut self, u: usize, after_v: usize, new_v: usize) {
        let list = &mut self.adj[u];
        let pos = list
            .iter()
            .position(|&x| x as usize == after_v)
            .expect("after_v missing");
        list.insert(pos + 1, new_v as u16);
    }

    /// Replace `old_v` with `new_v` or remove `old_v` from `adj[u]`.
    pub fn remove_neighbor(&mut self, u: usize, old_v: usize) {
        let list = &mut self.adj[u];
        let pos = list
            .iter()
            .position(|&x| x as usize == old_v)
            .expect("old_v missing");
        list.remove(pos);
    }

    /// Next neighbor after `v` in CCW order around `u`.
    #[inline]
    pub fn next_ccw(&self, u: usize, v: usize) -> usize {
        let list = &self.adj[u];
        let pos = list.iter().position(|&x| x as usize == v).unwrap();
        list[(pos + 1) % list.len()] as usize
    }

    /// Verify Euler formula, simplicity, and that every corner (u -> v -> w) forms a triangle.
    pub fn validate_triangulation(&self) -> bool {
        if self.n < 4 {
            return false;
        }
        let m = self.edge_count();
        if m != 3 * self.n - 6 {
            return false;
        }
        // Check outer face (v1, vn, v2) exists in CCW order around the exterior
        if self.next_ccw(self.v1, self.vn) != self.v2 {
            return false;
        }
        if self.next_ccw(self.vn, self.v2) != self.v1 {
            return false;
        }
        if self.next_ccw(self.v2, self.v1) != self.vn {
            return false;
        }

        // Every directed edge (u -> v) must have right-side (CCW interior) triangle (u, v, w)
        // except the three outer-face boundary arcs (v1->vn, vn->v2, v2->v1) which bound the outer face.
        let mut face_count = 0usize;
        for u in 0..self.n {
            // Check no duplicate neighbors or self-loops
            let list = &self.adj[u];
            if list.len() < 3 {
                return false;
            }
            for i in 0..list.len() {
                let v = list[i] as usize;
                if v == u {
                    return false;
                }
                for j in (i + 1)..list.len() {
                    if list[j] as usize == v {
                        return false;
                    }
                }
                // Next CCW neighbor around u is w: (u, v, w) must share edge (v, w)
                let w = list[(i + 1) % list.len()] as usize;
                if !self.has_edge(v, w) {
                    return false;
                }
                // Around v, u -> w? Check if (u, v, w) is a 3-cycle in CCW order
                if self.next_ccw(v, w) == u && self.next_ccw(w, u) == v {
                    face_count += 1;
                }
            }
        }
        // 2n - 5 internal triangles + 1 outer triangle (counted 3 times each) = (2n - 4) * 3
        let _ = vec![0u8; 0];
        face_count == (2 * self.n - 4) * 3
    }
}
