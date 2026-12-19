use core::cmp::Ordering;
use glam::Vec2;
use libm::sqrtf;
use std::collections::BinaryHeap;

pub const GRID_W: usize = 64;
pub const GRID_H: usize = 64;
pub const GRID_CELLS: usize = GRID_W * GRID_H;
pub const IMPASSABLE: u8 = 255;
const INF_COST: u32 = u32::MAX / 4;

#[derive(Copy, Clone, Eq, PartialEq)]
struct HeapNode {
    dist: u32,
    idx: usize,
}

impl Ord for HeapNode {
    fn cmp(&self, other: &Self) -> Ordering {
        other.dist.cmp(&self.dist).then_with(|| other.idx.cmp(&self.idx))
    }
}

impl PartialOrd for HeapNode {
    fn partial_cmp(&self, other: &Self) -> Option<Ordering> {
        Some(self.cmp(other))
    }
}

pub struct FlowField {
    pub cost: Vec<u8>,
    pub integration: Vec<u32>,
    pub flow: Vec<Vec2>,
}

impl FlowField {
    pub fn new() -> Self {
        Self {
            cost: vec![3; GRID_CELLS],
            integration: vec![INF_COST; GRID_CELLS],
            flow: vec![Vec2::ZERO; GRID_CELLS],
        }
    }

    pub fn build_terrain(&mut self, map_id: usize) {
        for y in 0..GRID_H {
            for x in 0..GRID_W {
                let idx = y * GRID_W + x;
                // Border cliffs
                if x == 0 || y == 0 || x == GRID_W - 1 || y == GRID_H - 1 {
                    self.cost[idx] = IMPASSABLE;
                    continue;
                }
                let mut c = 3u8; // open grass
                match map_id {
                    0 => {
                        // Canyon choke with twin gates & paved highway
                        if (x == 22 || x == 42) && !(y >= 14 && y <= 19) && !(y >= 44 && y <= 49) {
                            c = IMPASSABLE;
                        } else if y >= 15 && y <= 18 {
                            c = 1; // paved road
                        } else if (x >= 28 && x <= 36) && (y >= 24 && y <= 40) {
                            c = 8; // rocky mud
                        }
                    }
                    1 => {
                        // River crossing with two bridges & marsh banks
                        if x >= 29 && x <= 34 {
                            if (y >= 12 && y <= 16) || (y >= 46 && y <= 50) {
                                c = 1; // bridge deck
                            } else {
                                c = IMPASSABLE; // deep river
                            }
                        } else if (x >= 26 && x <= 37) && (y >= 20 && y <= 42) {
                            c = 10; // marsh
                        }
                    }
                    _ => {
                        // Concentric fortress rings with diagonal breaches
                        let dx = x as i32 - 32;
                        let dy = y as i32 - 32;
                        let r2 = dx * dx + dy * dy;
                        if (r2 >= 180 && r2 <= 220) && !(dx.abs() < 4 && dy < 0) && !(dy.abs() < 4 && dx > 0) {
                            c = IMPASSABLE;
                        } else if r2 >= 500 && r2 <= 560 && !(dx.abs() < 4 && dy > 0) && !(dy.abs() < 4 && dx < 0) {
                            c = IMPASSABLE;
                        } else if r2 < 100 {
                            c = 1;
                        } else if ((x + y) % 11) == 0 {
                            c = 6;
                        }
                    }
                }
                self.cost[idx] = c;
            }
        }
    }

    pub fn compute_dijkstra(&mut self, goals: &[(usize, usize)]) {
        self.integration.fill(INF_COST);
        let mut heap = BinaryHeap::with_capacity(GRID_CELLS);

        for &(gx, gy) in goals {
            if gx < GRID_W && gy < GRID_H {
                let idx = gy * GRID_W + gx;
                if self.cost[idx] != IMPASSABLE {
                    self.integration[idx] = 0;
                    heap.push(HeapNode { dist: 0, idx });
                }
            }
        }

        // Fixed-point step scaling: cardinal = 100 * cost, diagonal = 141 * cost
        const DIRS: [(i32, i32, u32); 8] = [
            (1, 0, 100),
            (-1, 0, 100),
            (0, 1, 100),
            (0, -1, 100),
            (1, 1, 141),
            (1, -1, 141),
            (-1, 1, 141),
            (-1, -1, 141),
        ];

        while let Some(HeapNode { dist, idx }) = heap.pop() {
            if dist > self.integration[idx] {
                continue;
            }
            let cx = (idx % GRID_W) as i32;
            let cy = (idx / GRID_W) as i32;

            for &(dx, dy, scale) in &DIRS {
                let nx = cx + dx;
                let ny = cy + dy;
                if nx < 0 || ny < 0 || nx >= GRID_W as i32 || ny >= GRID_H as i32 {
                    continue;
                }
                let nidx = (ny as usize) * GRID_W + (nx as usize);
                let ncost = self.cost[nidx];
                if ncost == IMPASSABLE {
                    continue;
                }
                // Prevent diagonal corner cutting across impassable tiles
                if dx != 0 && dy != 0 {
                    let c1 = self.cost[(cy as usize) * GRID_W + (nx as usize)];
                    let c2 = self.cost[(ny as usize) * GRID_W + (cx as usize)];
                    if c1 == IMPASSABLE || c2 == IMPASSABLE {
                        continue;
                    }
                }
                let step = scale * (ncost as u32);
                let ndist = dist + step;
                if ndist < self.integration[nidx] {
                    self.integration[nidx] = ndist;
                    heap.push(HeapNode { dist: ndist, idx: nidx });
                }
            }
        }
    }

    pub fn build_flow_vectors(&mut self, goals: &[(usize, usize)]) {
        for y in 0..GRID_H {
            for x in 0..GRID_W {
                let idx = y * GRID_W + x;
                if self.cost[idx] == IMPASSABLE || self.integration[idx] >= INF_COST {
                    self.flow[idx] = Vec2::ZERO;
                    continue;
                }

                // Sample 4 cardinal neighbors for smooth potential gradient, clamping at walls
                let cur = self.integration[idx] as f32;
                let left = if x > 0 && self.cost[idx - 1] != IMPASSABLE {
                    self.integration[idx - 1] as f32
                } else {
                    cur + 250.0
                };
                let right = if x + 1 < GRID_W && self.cost[idx + 1] != IMPASSABLE {
                    self.integration[idx + 1] as f32
                } else {
                    cur + 250.0
                };
                let up = if y > 0 && self.cost[idx - GRID_W] != IMPASSABLE {
                    self.integration[idx - GRID_W] as f32
                } else {
                    cur + 250.0
                };
                let down = if y + 1 < GRID_H && self.cost[idx + GRID_W] != IMPASSABLE {
                    self.integration[idx + GRID_W] as f32
                } else {
                    cur + 250.0
                };

                let mut gx = left - right;
                let mut gy = up - down;

                // Fallback to steepest 8-neighbor if local saddle gives zero gradient
                if gx * gx + gy * gy < 1e-3 {
                    let mut best_d = self.integration[idx];
                    let mut bx = 0.0f32;
                    let mut by = 0.0f32;
                    for dy in -1i32..=1 {
                        for dx in -1i32..=1 {
                            if dx == 0 && dy == 0 {
                                continue;
                            }
                            let nx = x as i32 + dx;
                            let ny = y as i32 + dy;
                            if nx >= 0 && ny >= 0 && nx < GRID_W as i32 && ny < GRID_H as i32 {
                                let nidx = (ny as usize) * GRID_W + (nx as usize);
                                if self.integration[nidx] < best_d {
                                    best_d = self.integration[nidx];
                                    bx = dx as f32;
                                    by = dy as f32;
                                }
                            }
                        }
                    }
                    gx = bx;
                    gy = by;
                }

                let len = sqrtf(gx * gx + gy * gy);
                self.flow[idx] = if len > 1e-5 {
                    Vec2::new(gx / len, gy / len)
                } else {
                    Vec2::ZERO
                };
            }
        }

        for &(gx, gy) in goals {
            if gx < GRID_W && gy < GRID_H {
                self.flow[gy * GRID_W + gx] = Vec2::ZERO;
            }
        }
    }

    pub fn sample_flow(&self, pos: Vec2) -> Vec2 {
        let fx = pos.x.clamp(1.0, (GRID_W - 2) as f32);
        let fy = pos.y.clamp(1.0, (GRID_H - 2) as f32);
        let x0 = (fx as usize).min(GRID_W - 2);
        let y0 = (fy as usize).min(GRID_H - 2);
        let tx = fx - x0 as f32;
        let ty = fy - y0 as f32;

        let f00 = self.flow[y0 * GRID_W + x0];
        let f10 = self.flow[y0 * GRID_W + x0 + 1];
        let f01 = self.flow[(y0 + 1) * GRID_W + x0];
        let f11 = self.flow[(y0 + 1) * GRID_W + x0 + 1];

        let top = f00 * (1.0 - tx) + f10 * tx;
        let bot = f01 * (1.0 - tx) + f11 * tx;
        let v = top * (1.0 - ty) + bot * ty;
        let l2 = v.length_squared();
        if l2 > 1e-6 {
            v / sqrtf(l2)
        } else {
            Vec2::ZERO
        }
    }
}
