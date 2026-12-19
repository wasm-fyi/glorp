use crate::bodies::{simd_aabb_overlap, Body, Pair, NUM_BODIES};
use core::hash::Hasher;
use rustc_hash::FxHasher;

pub const N_LEVELS: usize = 4;
pub const BUCKETS_PER_LEVEL: usize = 1024; // power of two
pub const BUCKET_MASK: usize = BUCKETS_PER_LEVEL - 1;
pub const BITMASK_WORDS: usize = BUCKETS_PER_LEVEL / 64;

// Power-of-two cell sizes: 0.5, 2.0, 8.0, 32.0 (4x ratio per tier -> max object radius = 0.5 * cell_size)
pub const CELL_SIZES: [f32; N_LEVELS] = [0.5, 2.0, 8.0, 32.0];
pub const INV_CELL_SIZES: [f32; N_LEVELS] = [2.0, 0.5, 0.125, 0.03125];

// 27 signed 8-bit offsets in [-1, 0, +1]^3 (exercises sign-extension i32.extend8_s)
static NEIGHBOR_DX: [i8; 27] = [
    -1, 0, 1, -1, 0, 1, -1, 0, 1, -1, 0, 1, -1, 0, 1, -1, 0, 1, -1, 0, 1, -1, 0, 1, -1, 0, 1,
];
static NEIGHBOR_DY: [i8; 27] = [
    -1, -1, -1, 0, 0, 0, 1, 1, 1, -1, -1, -1, 0, 0, 0, 1, 1, 1, -1, -1, -1, 0, 0, 0, 1, 1, 1,
];
static NEIGHBOR_DZ: [i8; 27] = [
    -1, -1, -1, -1, -1, -1, -1, -1, -1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 1, 1, 1, 1, 1,
];

pub struct HierarchicalGrid {
    pub heads: [[i32; BUCKETS_PER_LEVEL]; N_LEVELS],
    pub bucket_masks: [[u64; BITMASK_WORDS]; N_LEVELS],
    pub occupied_levels_mask: u32,
    pub next_body: [i32; NUM_BODIES],
    pub body_level: [u8; NUM_BODIES],
    pub cell_x: [i16; NUM_BODIES],
    pub cell_y: [i16; NUM_BODIES],
    pub cell_z: [i16; NUM_BODIES],
    pub level_counts: [u32; N_LEVELS],
}

impl HierarchicalGrid {
    pub fn new() -> Self {
        Self {
            heads: [[-1; BUCKETS_PER_LEVEL]; N_LEVELS],
            bucket_masks: [[0; BITMASK_WORDS]; N_LEVELS],
            occupied_levels_mask: 0,
            next_body: [-1; NUM_BODIES],
            body_level: [0; NUM_BODIES],
            cell_x: [0; NUM_BODIES],
            cell_y: [0; NUM_BODIES],
            cell_z: [0; NUM_BODIES],
            level_counts: [0; N_LEVELS],
        }
    }

    #[inline]
    fn hash_cell(cx: i16, cy: i16, cz: i16) -> usize {
        let mut h = FxHasher::default();
        h.write_i16(cx);
        h.write_i16(cy);
        h.write_i16(cz);
        (h.finish() as usize) & BUCKET_MASK
    }

    #[inline]
    fn floor_coord(x: f32, inv_size: f32) -> i16 {
        let v = x * inv_size;
        let i = v as i32;
        let f = if (i as f32) > v { i - 1 } else { i };
        f as i16
    }

    pub fn rebuild(&mut self, bodies: &[Body]) {
        self.occupied_levels_mask = 0;
        self.level_counts = [0; N_LEVELS];
        for lvl in 0..N_LEVELS {
            self.heads[lvl].fill(-1);
            self.bucket_masks[lvl].fill(0);
        }

        for (i, b) in bodies.iter().enumerate() {
            // Assign body to smallest grid tier where cell_size >= 2.0 * radius
            let diam = 2.0 * b.radius;
            let mut lvl = N_LEVELS - 1;
            for l in 0..N_LEVELS {
                if CELL_SIZES[l] >= diam {
                    lvl = l;
                    break;
                }
            }

            let inv = INV_CELL_SIZES[lvl];
            let cx = Self::floor_coord(b.pos.x, inv);
            let cy = Self::floor_coord(b.pos.y, inv);
            let cz = Self::floor_coord(b.pos.z, inv);

            let bucket = Self::hash_cell(cx, cy, cz);
            self.next_body[i] = self.heads[lvl][bucket];
            self.heads[lvl][bucket] = i as i32;
            self.body_level[i] = lvl as u8;
            self.cell_x[i] = cx;
            self.cell_y[i] = cy;
            self.cell_z[i] = cz;

            self.occupied_levels_mask |= 1u32 << lvl;
            self.bucket_masks[lvl][bucket >> 6] |= 1u64 << (bucket & 63);
            self.level_counts[lvl] += 1;
        }
    }

    /// Queries all candidate overlapping pairs across the 4-level hierarchy without duplicates
    /// or false negatives: for body i at level L_i, check all occupied levels L >= L_i.
    /// Since r_i <= 0.5*s_L and r_j <= 0.5*s_L, r_i + r_j <= s_L, so checking the 3x3x3
    /// cell neighborhood at level L guarantees 100% recall!
    pub fn query_pairs(&self, bodies: &[Body], out_pairs: &mut Vec<Pair>) {
        out_pairs.clear();
        let n = bodies.len();

        for i in 0..n {
            let bi = &bodies[i];
            let li = self.body_level[i] as usize;

            for lvl in li..N_LEVELS {
                if (self.occupied_levels_mask & (1u32 << lvl)) == 0 {
                    continue;
                }

                let inv = INV_CELL_SIZES[lvl];
                let bx = if lvl == li { self.cell_x[i] } else { Self::floor_coord(bi.pos.x, inv) };
                let by = if lvl == li { self.cell_y[i] } else { Self::floor_coord(bi.pos.y, inv) };
                let bz = if lvl == li { self.cell_z[i] } else { Self::floor_coord(bi.pos.z, inv) };

                for k in 0..27 {
                    // Signed i8 -> i16 sign-extension
                    let nx = bx.wrapping_add(NEIGHBOR_DX[k] as i16);
                    let ny = by.wrapping_add(NEIGHBOR_DY[k] as i16);
                    let nz = bz.wrapping_add(NEIGHBOR_DZ[k] as i16);

                    let bucket = Self::hash_cell(nx, ny, nz);
                    // O(1) bitmask skip if hash bucket is empty
                    if (self.bucket_masks[lvl][bucket >> 6] & (1u64 << (bucket & 63))) == 0 {
                        continue;
                    }

                    let mut j_idx = self.heads[lvl][bucket];
                    while j_idx >= 0 {
                        let j = j_idx as usize;
                        j_idx = self.next_body[j];

                        // Canonical tie-breaking: same level requires j > i; higher level always emits (min, max)
                        if lvl == li && j <= i {
                            continue;
                        }
                        if self.cell_x[j] != nx || self.cell_y[j] != ny || self.cell_z[j] != nz {
                            continue;
                        }

                        let bj = &bodies[j];
                        if !simd_aabb_overlap(bi, bj) {
                            continue;
                        }

                        let diff = bi.pos - bj.pos;
                        let rsum = bi.radius + bj.radius;
                        if diff.length_squared() <= rsum * rsum {
                            let (a, b) = if i < j { (i as u16, j as u16) } else { (j as u16, i as u16) };
                            out_pairs.push(Pair { a, b });
                        }
                    }
                }
            }
        }
    }
}
