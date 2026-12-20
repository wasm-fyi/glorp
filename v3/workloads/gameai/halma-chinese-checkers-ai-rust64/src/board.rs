use smallvec::SmallVec;
use xxhash_rust::xxh64::xxh64;

pub const INVALID_CELL: u8 = 255;

/// Standard 8x8 Square Halma board (64 cells, 10-piece corner camps, 8-neighbor connectivity)
/// and 121-cell Hex Chinese Checkers star board (cube coords mapped to 0..121, 6-neighbor).
pub const MAX_CELLS: usize = 121;
pub const MAX_DIRS: usize = 8;

/// Static topology & progress-potential table for a Halma or Chinese Checkers board.
pub struct BoardTopo {
    pub num_cells: usize,
    pub num_dirs: usize,
    /// Neighbor cell index for each cell & direction, or INVALID_CELL.
    pub step_nbr: [[u8; MAX_DIRS]; MAX_CELLS],
    /// Jump landing cell index for each cell & direction (2 steps in dir), or INVALID_CELL.
    pub jump_nbr: [[u8; MAX_DIRS]; MAX_CELLS],
    /// Integer progress score toward Player 1's goal camp (higher = closer to goal).
    pub p1_progress: [i32; MAX_CELLS],
    /// Integer progress score toward Player 2's goal camp (higher = closer to goal).
    pub p2_progress: [i32; MAX_CELLS],
    /// Bitmask / flag for camp membership: 0 = neutral, 1 = P1 start camp, 2 = P2 start camp.
    pub camp: [u8; MAX_CELLS],
    /// Coordinates (x, y) for distance / lane cohesion scoring.
    pub coord: [(i16, i16); MAX_CELLS],
}

impl BoardTopo {
    pub fn new_square_8() -> Self {
        let mut topo = Self {
            num_cells: 64,
            num_dirs: 8,
            step_nbr: [[INVALID_CELL; MAX_DIRS]; MAX_CELLS],
            jump_nbr: [[INVALID_CELL; MAX_DIRS]; MAX_CELLS],
            p1_progress: [0; MAX_CELLS],
            p2_progress: [0; MAX_CELLS],
            camp: [0; MAX_CELLS],
            coord: [(0, 0); MAX_CELLS],
        };
        const DIRS: [(i32, i32); 8] = [
            (1, 0),
            (0, 1),
            (1, 1),
            (-1, 1),
            (-1, 0),
            (0, -1),
            (-1, -1),
            (1, -1),
        ];

        for r in 0..8i32 {
            for c in 0..8i32 {
                let idx = (r * 8 + c) as usize;
                topo.coord[idx] = (c as i16, r as i16);
                // P1 starts at top-left (r+c <= 3), moves to bottom-right (r+c >= 11).
                topo.p1_progress[idx] = (r + c) * 10 - (r - c).abs();
                topo.p2_progress[idx] = (14 - (r + c)) * 10 - (r - c).abs();
                if r + c <= 3 {
                    topo.camp[idx] = 1;
                } else if r + c >= 11 {
                    topo.camp[idx] = 2;
                }
                for (d, &(dc, dr)) in DIRS.iter().enumerate() {
                    let nc = c + dc;
                    let nr = r + dr;
                    if (0..8).contains(&nc) && (0..8).contains(&nr) {
                        topo.step_nbr[idx][d] = (nr * 8 + nc) as u8;
                    }
                    let jc = c + 2 * dc;
                    let jr = r + 2 * dr;
                    if (0..8).contains(&jc) && (0..8).contains(&jr) {
                        topo.jump_nbr[idx][d] = (jr * 8 + jc) as u8;
                    }
                }
            }
        }
        topo
    }

    pub fn new_hex_star_121() -> Self {
        let mut topo = Self {
            num_cells: 121,
            num_dirs: 6,
            step_nbr: [[INVALID_CELL; MAX_DIRS]; MAX_CELLS],
            jump_nbr: [[INVALID_CELL; MAX_DIRS]; MAX_CELLS],
            p1_progress: [0; MAX_CELLS],
            p2_progress: [0; MAX_CELLS],
            camp: [0; MAX_CELLS],
            coord: [(0, 0); MAX_CELLS],
        };

        // Standard 6-pointed Chinese Checkers star in cube coordinates (x, y, z) with x+y+z=0:
        // Valid iff at least two of |x|, |y|, |z| <= 4 and all <= 8.
        // Wait: standard 121-cell star has triangles of side 4:
        // Union of two inverted triangles of side 13:
        // Triangle A: x <= 4, y <= 4, z <= 4 -> sum=0 -> min >= -8
        // Triangle B: x >= -4, y >= -4, z >= -4 -> max <= 8
        // Let's verify count: each triangle of side 13 has 13*14/2 = 91 cells.
        // Intersection (central hexagon of radius 4) has 61 cells.
        // 91 + 91 - 61 = 121 cells! Exact!
        let mut coords: [(i8, i8, i8); 121] = [(0, 0, 0); 121];
        let mut lookup = [[INVALID_CELL; 17]; 17]; // indexed by (x+8, z+8)
        let mut count = 0usize;

        for z in -8i8..=8i8 {
            for x in -8i8..=8i8 {
                let y = -x - z;
                let in_a = x <= 4 && y <= 4 && z <= 4;
                let in_b = x >= -4 && y >= -4 && z >= -4;
                if in_a || in_b {
                    coords[count] = (x, y, z);
                    lookup[(x + 8) as usize][(z + 8) as usize] = count as u8;
                    count += 1;
                }
            }
        }
        debug_assert_eq!(count, 121);

        const HEX_DIRS: [(i8, i8, i8); 6] = [
            (1, -1, 0),
            (1, 0, -1),
            (0, 1, -1),
            (-1, 1, 0),
            (-1, 0, 1),
            (0, -1, 1),
        ];

        for i in 0..121 {
            let (x, y, z) = coords[i];
            topo.coord[i] = (x as i16, z as i16);
            // P1 starts in north camp (z <= -5, 10 cells) -> goal south camp (z >= 5, 10 cells).
            // Progress along -z -> +z axis, plus mild center-axis preference (-|x - y|).
            topo.p1_progress[i] = (z as i32 + 8) * 16 - (x as i32 - y as i32).abs();
            topo.p2_progress[i] = (8 - z as i32) * 16 - (x as i32 - y as i32).abs();
            if z <= -5 {
                topo.camp[i] = 1;
            } else if z >= 5 {
                topo.camp[i] = 2;
            }

            for (d, &(dx, dy, dz)) in HEX_DIRS.iter().enumerate() {
                let nx = x + dx;
                let ny = y + dy;
                let nz = z + dz;
                if (-8..=8).contains(&nx) && (-8..=8).contains(&nz) {
                    let _ = ny;
                    topo.step_nbr[i][d] = lookup[(nx + 8) as usize][(nz + 8) as usize];
                }
                let jx = x + 2 * dx;
                let jy = y + 2 * dy;
                let jz = z + 2 * dz;
                if (-8..=8).contains(&jx) && (-8..=8).contains(&jz) {
                    let _ = jy;
                    topo.jump_nbr[i][d] = lookup[(jx + 8) as usize][(jz + 8) as usize];
                }
            }
        }

        topo
    }
}

/// Compact board state supporting up to 121 cells (0 = empty, 1 = P1, 2 = P2).
#[derive(Clone)]
pub struct BoardState {
    pub cells: [u8; MAX_CELLS],
    pub num_cells: usize,
}

impl BoardState {
    pub fn new_initial(topo: &BoardTopo) -> Self {
        let mut s = Self {
            cells: [0; MAX_CELLS],
            num_cells: topo.num_cells,
        };
        for i in 0..topo.num_cells {
            s.cells[i] = topo.camp[i];
        }
        s
    }

    #[inline]
    pub fn hash64(&self) -> u64 {
        xxh64(&self.cells[..self.num_cells], 0x517cc1b727220a95)
    }

    pub fn apply_move(&mut self, mv: &HalmaMove) {
        let p = self.cells[mv.from as usize];
        self.cells[mv.from as usize] = 0;
        self.cells[mv.to as usize] = p;
    }

    pub fn is_won(&self, topo: &BoardTopo, player: u8) -> bool {
        let target_camp = if player == 1 { 2 } else { 1 };
        let mut in_target = 0usize;
        for i in 0..topo.num_cells {
            if topo.camp[i] == target_camp {
                if self.cells[i] != player {
                    return false;
                }
                in_target += 1;
            }
        }
        in_target == 10
    }
}

#[derive(Clone)]
pub struct HalmaMove {
    pub from: u8,
    pub to: u8,
    pub hops: u8,
    pub path: SmallVec<[u8; 8]>,
    pub delta_progress: i32,
}
