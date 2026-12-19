use crate::aabb::Aabb2;

pub const MAX_BODIES: usize = 384;
pub const MAX_NODES: usize = 2048;
pub const MAX_DEPTH: u8 = 7;
pub const WORLD_HALF: f32 = 128.0;
pub const NO_IDX: i32 = -1;

#[derive(Copy, Clone)]
pub struct BodySlot {
    pub aabb: Aabb2,
    pub vx: f32,
    pub vy: f32,
    pub mass: f32,
    pub node_idx: i32,
    pub next_in_node: i32,
}

impl BodySlot {
    pub const fn empty() -> Self {
        Self {
            aabb: Aabb2::zero(),
            vx: 0.0,
            vy: 0.0,
            mass: 1.0,
            node_idx: NO_IDX,
            next_in_node: NO_IDX,
        }
    }
}

#[derive(Copy, Clone)]
pub struct QuadNode {
    pub cx: f32,
    pub cy: f32,
    pub half_size: f32, // loose half-size = 2.0 * half_size
    pub children: [i32; 4],
    pub head: i32,      // intrusive linked list head into bodies[]
    pub subtree_count: u32,
    pub depth: u8,
}

impl QuadNode {
    pub const fn empty() -> Self {
        Self {
            cx: 0.0,
            cy: 0.0,
            half_size: 0.0,
            children: [NO_IDX; 4],
            head: NO_IDX,
            subtree_count: 0,
            depth: 0,
        }
    }
}

pub struct LooseQuadtree {
    pub nodes: [QuadNode; MAX_NODES],
    pub node_count: usize,
    pub bodies: [BodySlot; MAX_BODIES],
    pub body_count: usize,
    pub stack: [i32; 256],
}

impl LooseQuadtree {
    pub const fn new() -> Self {
        Self {
            nodes: [QuadNode::empty(); MAX_NODES],
            node_count: 0,
            bodies: [BodySlot::empty(); MAX_BODIES],
            body_count: 0,
            stack: [0; 256],
        }
    }

    pub fn clear_tree(&mut self) {
        self.node_count = 1;
        self.nodes[0] = QuadNode {
            cx: 0.0,
            cy: 0.0,
            half_size: WORLD_HALF,
            children: [NO_IDX; 4],
            head: NO_IDX,
            subtree_count: 0,
            depth: 0,
        };
        for i in 0..self.body_count {
            self.bodies[i].node_idx = NO_IDX;
            self.bodies[i].next_in_node = NO_IDX;
        }
    }

    #[inline]
    fn alloc_child(&mut self, parent_idx: usize, quad: usize) -> i32 {
        let existing = self.nodes[parent_idx].children[quad];
        if existing != NO_IDX {
            return existing;
        }
        if self.node_count >= MAX_NODES {
            return NO_IDX;
        }
        let idx = self.node_count;
        self.node_count += 1;

        let p = self.nodes[parent_idx];
        let ch_half = 0.5 * p.half_size;
        let ox = if (quad & 1) != 0 { ch_half } else { -ch_half };
        let oy = if (quad & 2) != 0 { ch_half } else { -ch_half };

        self.nodes[idx] = QuadNode {
            cx: p.cx + ox,
            cy: p.cy + oy,
            half_size: ch_half,
            children: [NO_IDX; 4],
            head: NO_IDX,
            subtree_count: 0,
            depth: p.depth + 1,
        };
        self.nodes[parent_idx].children[quad] = idx as i32;
        idx as i32
    }

    pub fn insert_body(&mut self, body_id: usize) {
        let aabb = self.bodies[body_id].aabb;
        let max_h = aabb.max_half();
        let mut cur = 0usize;

        loop {
            self.nodes[cur].subtree_count += 1;
            let node = self.nodes[cur];
            let child_half = 0.5 * node.half_size;

            // Loose quadtree rule: any body with max_half <= child_half whose center
            // lies inside the child's tight cell fits strictly inside its 2x loose cell.
            if node.depth >= MAX_DEPTH || max_h > child_half {
                break;
            }
            let qx = if aabb.cx >= node.cx { 1usize } else { 0usize };
            let qy = if aabb.cy >= node.cy { 2usize } else { 0usize };
            let q = qx | qy;
            let child = self.alloc_child(cur, q);
            if child == NO_IDX {
                break;
            }
            cur = child as usize;
        }

        self.bodies[body_id].node_idx = cur as i32;
        self.bodies[body_id].next_in_node = self.nodes[cur].head;
        self.nodes[cur].head = body_id as i32;
    }

    pub fn rebuild(&mut self) {
        self.clear_tree();
        for i in 0..self.body_count {
            self.insert_body(i);
        }
    }

    /// Queries all bodies whose AABBs overlap `query` using 2x loose cell bounds.
    pub fn query_aabb(&mut self, query: &Aabb2, out_hits: &mut [u16]) -> usize {
        let mut sp = 1usize;
        self.stack[0] = 0;
        let mut hit_count = 0usize;

        while sp > 0 {
            sp -= 1;
            let nidx = self.stack[sp] as usize;
            let node = self.nodes[nidx];
            if node.subtree_count == 0 {
                continue;
            }
            // Loose cell extent is 2.0 * half_size
            let loose_half = 2.0 * node.half_size;
            if !query.overlaps_square(node.cx, node.cy, loose_half) {
                continue;
            }

            let mut b = node.head;
            while b != NO_IDX {
                let bu = b as usize;
                if self.bodies[bu].aabb.overlaps(query) {
                    if hit_count < out_hits.len() {
                        out_hits[hit_count] = bu as u16;
                    }
                    hit_count += 1;
                }
                b = self.bodies[bu].next_in_node;
            }

            for c in 0..4 {
                let ch = node.children[c];
                if ch != NO_IDX && sp < self.stack.len() {
                    self.stack[sp] = ch;
                    sp += 1;
                }
            }
        }
        hit_count
    }

    /// Finds all overlapping broadphase pairs (i < j) via loose-quadtree traversal.
    pub fn collect_all_pairs<F: FnMut(usize, usize)>(&mut self, mut on_pair: F) -> usize {
        let mut pair_count = 0usize;
        for i in 0..self.body_count {
            let qa = self.bodies[i].aabb;
            let mut sp = 1usize;
            self.stack[0] = 0;
            while sp > 0 {
                sp -= 1;
                let nidx = self.stack[sp] as usize;
                let node = self.nodes[nidx];
                if node.subtree_count == 0 {
                    continue;
                }
                if !qa.overlaps_square(node.cx, node.cy, 2.0 * node.half_size) {
                    continue;
                }

                let mut b = node.head;
                while b != NO_IDX {
                    let j = b as usize;
                    if j > i && qa.overlaps(&self.bodies[j].aabb) {
                        on_pair(i, j);
                        pair_count += 1;
                    }
                    b = self.bodies[j].next_in_node;
                }

                for c in 0..4 {
                    let ch = node.children[c];
                    if ch != NO_IDX && sp < self.stack.len() {
                        self.stack[sp] = ch;
                        sp += 1;
                    }
                }
            }
        }
        pair_count
    }

    pub fn raycast_closest(&mut self, ox: f32, oy: f32, dx: f32, dy: f32, max_t: f32) -> (i32, f32) {
        let inv_dx = if libm::fabsf(dx) > 1e-8 { 1.0 / dx } else { 1e12 };
        let inv_dy = if libm::fabsf(dy) > 1e-8 { 1.0 / dy } else { 1e12 };

        let mut best_id = NO_IDX;
        let mut best_t = max_t;
        let mut sp = 1usize;
        self.stack[0] = 0;

        while sp > 0 {
            sp -= 1;
            let nidx = self.stack[sp] as usize;
            let node = self.nodes[nidx];
            if node.subtree_count == 0 {
                continue;
            }
            let loose_box = Aabb2 {
                cx: node.cx,
                cy: node.cy,
                hx: 2.0 * node.half_size,
                hy: 2.0 * node.half_size,
            };
            if loose_box.ray_intersect(ox, oy, inv_dx, inv_dy, best_t).is_none() {
                continue;
            }

            let mut b = node.head;
            while b != NO_IDX {
                let bu = b as usize;
                if let Some(t) = self.bodies[bu].aabb.ray_intersect(ox, oy, inv_dx, inv_dy, best_t) {
                    if t < best_t {
                        best_t = t;
                        best_id = b;
                    }
                }
                b = self.bodies[bu].next_in_node;
            }

            for c in 0..4 {
                let ch = node.children[c];
                if ch != NO_IDX && sp < self.stack.len() {
                    self.stack[sp] = ch;
                    sp += 1;
                }
            }
        }
        (best_id, best_t)
    }

    pub fn verify_loose_invariant(&self) -> bool {
        for i in 0..self.body_count {
            let b = &self.bodies[i];
            if b.node_idx < 0 || (b.node_idx as usize) >= self.node_count {
                return false;
            }
            let n = &self.nodes[b.node_idx as usize];
            let loose = 2.0 * n.half_size + 1e-3;
            if libm::fabsf(b.aabb.cx - n.cx) + b.aabb.hx > loose {
                return false;
            }
            if libm::fabsf(b.aabb.cy - n.cy) + b.aabb.hy > loose {
                return false;
            }
        }
        true
    }
}
