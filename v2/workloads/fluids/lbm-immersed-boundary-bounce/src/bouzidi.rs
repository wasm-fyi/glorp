use crate::lattice::{obstacle_sdf, ObstacleGeometry, CELLS, CX, CY, NX, NY, OPP};

#[derive(Clone, Copy)]
pub struct BouzidiLink {
    pub fluid_idx: u16,
    pub back_idx: u16,
    pub dir: u8,
    pub opp: u8,
    pub q: f32,
}

pub struct BoundaryMesh {
    pub solid: [bool; CELLS],
    pub links: Vec<BouzidiLink>,
}

impl BoundaryMesh {
    pub fn build(geom: ObstacleGeometry) -> Self {
        let mut solid = [false; CELLS];
        for y in 0..NY {
            for x in 0..NX {
                // Top & bottom channel walls are standard solid boundaries
                if y == 0 || y == NY - 1 {
                    solid[y * NX + x] = true;
                } else {
                    solid[y * NX + x] = obstacle_sdf(x as f32, y as f32, geom) <= 0.0;
                }
            }
        }

        let mut links = Vec::with_capacity(256);
        for y in 1..(NY - 1) {
            for x in 1..(NX - 1) {
                let f_idx = y * NX + x;
                if solid[f_idx] {
                    continue;
                }
                for dir in 1..9usize {
                    let sx = x as i32 + CX[dir];
                    let sy = y as i32 + CY[dir];
                    if sx < 0 || sx >= NX as i32 || sy <= 0 || sy >= (NY as i32 - 1) {
                        continue;
                    }
                    let s_idx = sy as usize * NX + sx as usize;
                    if !solid[s_idx] {
                        continue;
                    }

                    // Bisection along lattice ray (x, y) -> (sx, sy) for exact sub-grid wall fraction q in (0, 1]
                    let mut lo = 0.0_f32;
                    let mut hi = 1.0_f32;
                    for _ in 0..14 {
                        let mid = 0.5 * (lo + hi);
                        let px = x as f32 + mid * CX[dir] as f32;
                        let py = y as f32 + mid * CY[dir] as f32;
                        if obstacle_sdf(px, py, geom) <= 0.0 {
                            hi = mid;
                        } else {
                            lo = mid;
                        }
                    }
                    let q = (0.5 * (lo + hi)).clamp(0.02, 0.99);

                    // Back neighbor x_f - c_k (fallback to x_f if solid/boundary)
                    let bx = x as i32 - CX[dir];
                    let by = y as i32 - CY[dir];
                    let back_idx = if bx >= 0 && bx < NX as i32 && by >= 0 && by < NY as i32 {
                        let bi = by as usize * NX + bx as usize;
                        if !solid[bi] {
                            bi as u16
                        } else {
                            f_idx as u16
                        }
                    } else {
                        f_idx as u16
                    };

                    links.push(BouzidiLink {
                        fluid_idx: f_idx as u16,
                        back_idx,
                        dir: dir as u8,
                        opp: OPP[dir] as u8,
                        q,
                    });
                }
            }
        }

        Self { solid, links }
    }
}
