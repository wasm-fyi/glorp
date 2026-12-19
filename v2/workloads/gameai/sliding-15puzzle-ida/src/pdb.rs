use crate::board::{NibbleBoard, NEIGHBORS, TRANSPOSE};

/// Disjoint 6-6-3 partition of tiles 1..15:
/// - P1 (6 tiles): [2, 3, 4, 7, 8, 12] -> goal positions [1, 2, 3, 6, 7, 11]
/// - P2 (6 tiles): [5, 9, 10, 13, 14, 15] -> transpose-symmetric to P1!
/// - P3 (3 tiles): [1, 6, 11] -> goal positions [0, 5, 10]
pub const P1_TILES: [usize; 6] = [2, 3, 4, 7, 8, 12];
pub const P2_TILES: [usize; 6] = [5, 9, 10, 13, 14, 15];
pub const P3_TILES: [usize; 3] = [1, 6, 11];

const P1_GOAL_POS: [u32; 6] = [1, 2, 3, 6, 7, 11];
const P3_GOAL_POS: [u32; 3] = [0, 5, 10];

pub const PDB6_SIZE: usize = 16 * 15 * 14 * 13 * 12 * 11; // 5,765,760
pub const PDB3_SIZE: usize = 16 * 15 * 14; // 3,360

const M6: [usize; 6] = [360_360, 24_024, 1_716, 132, 11, 1];
const M3: [usize; 3] = [210, 14, 1];

#[inline(always)]
pub fn rank6(p0: u32, p1: u32, p2: u32, p3: u32, p4: u32, p5: u32) -> usize {
    let mut mask: u32 = 1 << p0;
    let r1 = p1 - (mask & ((1 << p1) - 1)).count_ones();
    mask |= 1 << p1;
    let r2 = p2 - (mask & ((1 << p2) - 1)).count_ones();
    mask |= 1 << p2;
    let r3 = p3 - (mask & ((1 << p3) - 1)).count_ones();
    mask |= 1 << p3;
    let r4 = p4 - (mask & ((1 << p4) - 1)).count_ones();
    mask |= 1 << p4;
    let r5 = p5 - (mask & ((1 << p5) - 1)).count_ones();

    (p0 as usize) * M6[0]
        + (r1 as usize) * M6[1]
        + (r2 as usize) * M6[2]
        + (r3 as usize) * M6[3]
        + (r4 as usize) * M6[4]
        + (r5 as usize)
}

#[inline(always)]
fn rank6_packed(packed: u32) -> usize {
    let p0 = packed & 0xF;
    let p1 = (packed >> 4) & 0xF;
    let p2 = (packed >> 8) & 0xF;
    let p3 = (packed >> 12) & 0xF;
    let p4 = (packed >> 16) & 0xF;
    let p5 = (packed >> 20) & 0xF;
    rank6(p0, p1, p2, p3, p4, p5)
}

#[inline(always)]
pub fn rank3(p0: u32, p1: u32, p2: u32) -> usize {
    let mut mask: u32 = 1 << p0;
    let r1 = p1 - (mask & ((1 << p1) - 1)).count_ones();
    mask |= 1 << p1;
    let r2 = p2 - (mask & ((1 << p2) - 1)).count_ones();
    (p0 as usize) * M3[0] + (r1 as usize) * M3[1] + (r2 as usize)
}

#[inline(always)]
fn rank3_packed(packed: u32) -> usize {
    rank3(packed & 0xF, (packed >> 4) & 0xF, (packed >> 8) & 0xF)
}

pub struct Pdb663 {
    pub pdb6: Vec<u8>,
    pub pdb3: Vec<u8>,
}

impl Pdb663 {
    /// Builds the disjoint additive 6-6-3 pattern databases via level-synchronous BFS.
    /// P2 reuses P1 via exact diagonal-transpose symmetry.
    pub fn build() -> Self {
        let mut pdb6 = vec![0xFFu8; PDB6_SIZE];
        let goal6 = P1_GOAL_POS[0]
            | (P1_GOAL_POS[1] << 4)
            | (P1_GOAL_POS[2] << 8)
            | (P1_GOAL_POS[3] << 12)
            | (P1_GOAL_POS[4] << 16)
            | (P1_GOAL_POS[5] << 20);
        pdb6[rank6_packed(goal6)] = 0;

        let mut cur_front: Vec<u32> = Vec::with_capacity(900_000);
        let mut next_front: Vec<u32> = Vec::with_capacity(900_000);
        cur_front.push(goal6);

        let mut depth: u8 = 0;
        while !cur_front.is_empty() {
            let next_depth = depth + 1;
            next_front.clear();

            for &packed in &cur_front {
                let p0 = packed & 0xF;
                let p1 = (packed >> 4) & 0xF;
                let p2 = (packed >> 8) & 0xF;
                let p3 = (packed >> 12) & 0xF;
                let p4 = (packed >> 16) & 0xF;
                let p5 = (packed >> 20) & 0xF;
                let occ: u32 = (1 << p0) | (1 << p1) | (1 << p2) | (1 << p3) | (1 << p4) | (1 << p5);

                for k in 0..6u32 {
                    let shift = k * 4;
                    let pos = ((packed >> shift) & 0xF) as usize;
                    let clear_mask = !(0xFu32 << shift);
                    let nbs = NEIGHBORS[pos];
                    for d in 0..4 {
                        let nb = nbs[d];
                        if nb != 0xFF && (occ & (1u32 << nb)) == 0 {
                            let cand = (packed & clear_mask) | ((nb as u32) << shift);
                            let idx = rank6_packed(cand);
                            if pdb6[idx] == 0xFF {
                                pdb6[idx] = next_depth;
                                next_front.push(cand);
                            }
                        }
                    }
                }
            }

            core::mem::swap(&mut cur_front, &mut next_front);
            depth = next_depth;
        }

        // Build 3-tile PDB for P3 = [1, 6, 11]
        let mut pdb3 = vec![0xFFu8; PDB3_SIZE];
        let goal3 = P3_GOAL_POS[0] | (P3_GOAL_POS[1] << 4) | (P3_GOAL_POS[2] << 8);
        pdb3[rank3_packed(goal3)] = 0;

        cur_front.clear();
        cur_front.push(goal3);
        depth = 0;
        while !cur_front.is_empty() {
            let next_depth = depth + 1;
            next_front.clear();

            for &packed in &cur_front {
                let occ: u32 = (1 << (packed & 0xF))
                    | (1 << ((packed >> 4) & 0xF))
                    | (1 << ((packed >> 8) & 0xF));
                for k in 0..3u32 {
                    let shift = k * 4;
                    let pos = ((packed >> shift) & 0xF) as usize;
                    let clear_mask = !(0xFu32 << shift);
                    let nbs = NEIGHBORS[pos];
                    for d in 0..4 {
                        let nb = nbs[d];
                        if nb != 0xFF && (occ & (1u32 << nb)) == 0 {
                            let cand = (packed & clear_mask) | ((nb as u32) << shift);
                            let idx = rank3_packed(cand);
                            if pdb3[idx] == 0xFF {
                                pdb3[idx] = next_depth;
                                next_front.push(cand);
                            }
                        }
                    }
                }
            }

            core::mem::swap(&mut cur_front, &mut next_front);
            depth = next_depth;
        }

        Self { pdb6, pdb3 }
    }

    #[inline(always)]
    pub fn heuristic(&self, tile_pos: &[u8; 16]) -> u8 {
        let i1 = rank6(
            tile_pos[P1_TILES[0]] as u32,
            tile_pos[P1_TILES[1]] as u32,
            tile_pos[P1_TILES[2]] as u32,
            tile_pos[P1_TILES[3]] as u32,
            tile_pos[P1_TILES[4]] as u32,
            tile_pos[P1_TILES[5]] as u32,
        );
        let i2 = rank6(
            TRANSPOSE[tile_pos[P2_TILES[0]] as usize] as u32,
            TRANSPOSE[tile_pos[P2_TILES[1]] as usize] as u32,
            TRANSPOSE[tile_pos[P2_TILES[2]] as usize] as u32,
            TRANSPOSE[tile_pos[P2_TILES[3]] as usize] as u32,
            TRANSPOSE[tile_pos[P2_TILES[4]] as usize] as u32,
            TRANSPOSE[tile_pos[P2_TILES[5]] as usize] as u32,
        );
        let i3 = rank3(
            tile_pos[P3_TILES[0]] as u32,
            tile_pos[P3_TILES[1]] as u32,
            tile_pos[P3_TILES[2]] as u32,
        );
        self.pdb6[i1] + self.pdb6[i2] + self.pdb3[i3]
    }

    #[inline]
    pub fn heuristic_board(&self, board: NibbleBoard) -> u8 {
        let tp = board.extract_tile_positions();
        self.heuristic(&tp)
    }
}

/// Admissible Manhattan distance + Linear Conflict lower bound for 15-puzzle.
#[inline]
pub fn manhattan_linear_conflict(board: NibbleBoard) -> u8 {
    let mut dist: u8 = 0;
    let mut tiles = [0u8; 16];

    for pos in 0..16usize {
        let t = board.tile_at(pos as u8);
        tiles[pos] = t;
        if t != 0 {
            let goal = (t - 1) as usize;
            let dr = (pos >> 2).abs_diff(goal >> 2);
            let dc = (pos & 3).abs_diff(goal & 3);
            dist += (dr + dc) as u8;
        }
    }

    // Row linear conflicts
    for r in 0..4usize {
        let base = r * 4;
        for c1 in 0..3usize {
            let t1 = tiles[base + c1];
            if t1 == 0 || ((t1 - 1) as usize >> 2) != r {
                continue;
            }
            let gc1 = (t1 - 1) & 3;
            for c2 in (c1 + 1)..4usize {
                let t2 = tiles[base + c2];
                if t2 != 0 && ((t2 - 1) as usize >> 2) == r {
                    let gc2 = (t2 - 1) & 3;
                    if gc1 > gc2 {
                        dist += 2;
                    }
                }
            }
        }
    }

    // Column linear conflicts
    for c in 0..4usize {
        for r1 in 0..3usize {
            let t1 = tiles[r1 * 4 + c];
            if t1 == 0 || ((t1 - 1) as usize & 3) != c {
                continue;
            }
            let gr1 = (t1 - 1) >> 2;
            for r2 in (r1 + 1)..4usize {
                let t2 = tiles[r2 * 4 + c];
                if t2 != 0 && ((t2 - 1) as usize & 3) == c {
                    let gr2 = (t2 - 1) >> 2;
                    if gr1 > gr2 {
                        dist += 2;
                    }
                }
            }
        }
    }

    dist
}
