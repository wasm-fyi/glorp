use rand_chacha::ChaCha8Rng;
use rand_core::{RngCore, SeedableRng};

pub const GRID_N: usize = 10;
pub const NUM_CELLS: usize = GRID_N * GRID_N;
pub const NUM_SHIPS: usize = 5;
pub const SHIP_LENS: [u8; NUM_SHIPS] = [5, 4, 3, 3, 2];

#[derive(Copy, Clone, Eq, PartialEq)]
pub enum CellState {
    Unknown = 0,
    Miss = 1,
    Hit = 2,
    Sunk = 3,
}

#[derive(Copy, Clone, Eq, PartialEq)]
pub enum ShotOutcome {
    AlreadyTried,
    Miss,
    Hit,
    Sunk(usize),
}

pub struct HiddenFleet {
    /// -1 = water, 0..4 = ship index
    pub ship_at: [i8; NUM_CELLS],
    pub ship_hits: [u8; NUM_SHIPS],
    pub ship_sunk: [bool; NUM_SHIPS],
    pub remaining_ships: usize,
}

impl HiddenFleet {
    pub fn generate(seed: u64) -> Self {
        let mut rng = ChaCha8Rng::seed_from_u64(seed);
        let mut ship_at = [-1i8; NUM_CELLS];

        for (s_idx, &len) in SHIP_LENS.iter().enumerate() {
            let l = len as usize;
            let mut placed = false;
            for _attempt in 0..512 {
                let horiz = (rng.next_u32() & 1) == 0;
                let r = (rng.next_u32() as usize) % if horiz { GRID_N } else { GRID_N - l + 1 };
                let c = (rng.next_u32() as usize) % if horiz { GRID_N - l + 1 } else { GRID_N };

                let mut ok = true;
                for k in 0..l {
                    let rr = if horiz { r } else { r + k };
                    let cc = if horiz { c + k } else { c };
                    if ship_at[rr * GRID_N + cc] >= 0 {
                        ok = false;
                        break;
                    }
                }
                if ok {
                    for k in 0..l {
                        let rr = if horiz { r } else { r + k };
                        let cc = if horiz { c + k } else { c };
                        ship_at[rr * GRID_N + cc] = s_idx as i8;
                    }
                    placed = true;
                    break;
                }
            }
            if !placed {
                // Deterministic fallback scan
                'outer: for r in 0..GRID_N {
                    for c in 0..=(GRID_N - l) {
                        let mut ok = true;
                        for k in 0..l {
                            if ship_at[r * GRID_N + c + k] >= 0 {
                                ok = false;
                                break;
                            }
                        }
                        if ok {
                            for k in 0..l {
                                ship_at[r * GRID_N + c + k] = s_idx as i8;
                            }
                            break 'outer;
                        }
                    }
                }
            }
        }

        Self {
            ship_at,
            ship_hits: [0; NUM_SHIPS],
            ship_sunk: [false; NUM_SHIPS],
            remaining_ships: NUM_SHIPS,
        }
    }

    pub fn fire(&mut self, cell: usize, view: &mut [CellState; NUM_CELLS]) -> ShotOutcome {
        if view[cell] != CellState::Unknown {
            return ShotOutcome::AlreadyTried;
        }
        let s = self.ship_at[cell];
        if s < 0 {
            view[cell] = CellState::Miss;
            return ShotOutcome::Miss;
        }
        let idx = s as usize;
        view[cell] = CellState::Hit;
        self.ship_hits[idx] += 1;
        if self.ship_hits[idx] == SHIP_LENS[idx] {
            self.ship_sunk[idx] = true;
            self.remaining_ships -= 1;
            for i in 0..NUM_CELLS {
                if self.ship_at[i] == s {
                    view[i] = CellState::Sunk;
                }
            }
            return ShotOutcome::Sunk(idx);
        }
        ShotOutcome::Hit
    }
}
