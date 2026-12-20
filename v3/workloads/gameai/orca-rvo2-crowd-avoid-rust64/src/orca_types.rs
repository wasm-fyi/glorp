use glam::Vec2;
use smallvec::SmallVec;

pub const RVO_EPSILON: f32 = 1.0e-5;

#[inline]
pub fn det(a: Vec2, b: Vec2) -> f32 {
    a.x * b.y - a.y * b.x
}

/// Signed area: > 0 iff `c` lies strictly to the left of directed line `a -> b`.
#[inline]
pub fn left_of(a: Vec2, b: Vec2, c: Vec2) -> f32 {
    det(a - c, b - a)
}

#[inline]
pub fn sqr(x: f32) -> f32 {
    x * x
}

pub fn dist_sq_point_line_segment(a: Vec2, b: Vec2, c: Vec2) -> f32 {
    let ab = b - a;
    let len_sq = ab.length_squared();
    if len_sq <= 1e-12 {
        return (c - a).length_squared();
    }
    let r = ((c - a).dot(ab)) / len_sq;
    if r < 0.0 {
        (c - a).length_squared()
    } else if r > 1.0 {
        (c - b).length_squared()
    } else {
        (c - (a + ab * r)).length_squared()
    }
}

/// Directed half-plane: all points `p` with `det(dir, p - point) >= 0`.
#[derive(Clone, Copy)]
pub struct OrcaLine {
    pub point: Vec2,
    pub dir: Vec2,
}

#[derive(Clone, Copy)]
pub struct Obstacle {
    pub point: Vec2,
    pub unit_dir: Vec2,
    pub next: usize,
    pub prev: usize,
    pub is_convex: bool,
    pub id: usize,
}

#[derive(Clone)]
pub struct Agent {
    pub id: usize,
    pub pos: Vec2,
    pub vel: Vec2,
    pub pref_vel: Vec2,
    pub new_vel: Vec2,
    pub goal: Vec2,
    pub radius: f32,
    pub max_speed: f32,
    pub neighbor_dist: f32,
    pub max_neighbors: usize,
    pub time_horizon: f32,
    pub time_horizon_obst: f32,
    pub agent_neighbors: SmallVec<[(f32, usize); 16]>,
    pub obst_neighbors: SmallVec<[(f32, usize); 8]>,
    pub orca_lines: SmallVec<[OrcaLine; 24]>,
}

impl Agent {
    pub fn new(id: usize, pos: Vec2, goal: Vec2, radius: f32, max_speed: f32) -> Self {
        Self {
            id,
            pos,
            vel: Vec2::ZERO,
            pref_vel: Vec2::ZERO,
            new_vel: Vec2::ZERO,
            goal,
            radius,
            max_speed,
            neighbor_dist: 15.0,
            max_neighbors: 12,
            time_horizon: 5.0,
            time_horizon_obst: 3.0,
            agent_neighbors: SmallVec::new(),
            obst_neighbors: SmallVec::new(),
            orca_lines: SmallVec::new(),
        }
    }

    pub fn insert_agent_neighbor(&mut self, other_idx: usize, dist_sq: f32, range_sq: &mut f32) {
        if other_idx == self.id {
            return;
        }
        if dist_sq >= *range_sq {
            return;
        }
        if self.agent_neighbors.len() < self.max_neighbors {
            self.agent_neighbors.push((dist_sq, other_idx));
        } else {
            // Replace farthest
            let last = self.agent_neighbors.len() - 1;
            self.agent_neighbors[last] = (dist_sq, other_idx);
        }

        // Insertion sort bubble up
        let mut i = self.agent_neighbors.len() - 1;
        while i > 0 && self.agent_neighbors[i - 1].0 > self.agent_neighbors[i].0 {
            self.agent_neighbors.swap(i - 1, i);
            i -= 1;
        }

        if self.agent_neighbors.len() == self.max_neighbors {
            *range_sq = self.agent_neighbors[self.agent_neighbors.len() - 1].0;
        }
    }

    pub fn insert_obstacle_neighbor(
        &mut self,
        obst_idx: usize,
        obstacles: &[Obstacle],
        range_sq: f32,
    ) {
        let o1 = &obstacles[obst_idx];
        let o2 = &obstacles[o1.next];
        let dist_sq = dist_sq_point_line_segment(o1.point, o2.point, self.pos);
        if dist_sq >= range_sq {
            return;
        }

        self.obst_neighbors.push((dist_sq, obst_idx));
        let mut i = self.obst_neighbors.len() - 1;
        while i > 0 && self.obst_neighbors[i - 1].0 > self.obst_neighbors[i].0 {
            self.obst_neighbors.swap(i - 1, i);
            i -= 1;
        }
    }
}
