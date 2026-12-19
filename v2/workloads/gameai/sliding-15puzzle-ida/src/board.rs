use core::arch::wasm32::*;

pub const GOAL_BOARD: u64 = 0x0FED_CBA9_8765_4321;

/// Direction indices: 0=Up, 1=Down, 2=Left, 3=Right
pub const DIR_UP: usize = 0;
pub const DIR_DOWN: usize = 1;
pub const DIR_LEFT: usize = 2;
pub const DIR_RIGHT: usize = 3;

pub const OPPOSITE_DIR: [usize; 4] = [DIR_DOWN, DIR_UP, DIR_RIGHT, DIR_LEFT];

/// Precomputed neighbor table for 4x4 positions (0xFF = out of bounds).
pub const NEIGHBORS: [[u8; 4]; 16] = build_neighbors();

const fn build_neighbors() -> [[u8; 4]; 16] {
    let mut table = [[0xFFu8; 4]; 16];
    let mut p = 0usize;
    while p < 16 {
        let r = p >> 2;
        let c = p & 3;
        if r > 0 {
            table[p][DIR_UP] = (p - 4) as u8;
        }
        if r < 3 {
            table[p][DIR_DOWN] = (p + 4) as u8;
        }
        if c > 0 {
            table[p][DIR_LEFT] = (p - 1) as u8;
        }
        if c < 3 {
            table[p][DIR_RIGHT] = (p + 1) as u8;
        }
        p += 1;
    }
    table
}

/// Diagonal transpose mapping (r, c) -> (c, r) for symmetric 6-tile PDB lookup.
pub const TRANSPOSE: [u8; 16] = [0, 4, 8, 12, 1, 5, 9, 13, 2, 6, 10, 14, 3, 7, 11, 15];

#[derive(Clone, Copy, PartialEq, Eq)]
pub struct NibbleBoard(pub u64);

impl NibbleBoard {
    #[inline]
    pub fn tile_at(self, pos: u8) -> u8 {
        ((self.0 >> (pos * 4)) & 0xF) as u8
    }

    #[inline]
    pub fn move_blank(self, blank_pos: u8, new_blank: u8) -> (Self, u8) {
        let tile = self.tile_at(new_blank);
        let t64 = tile as u64;
        let cleared = self.0 & !(0xFu64 << (new_blank * 4));
        let updated = cleared | (t64 << (blank_pos * 4));
        (NibbleBoard(updated), tile)
    }

    /// Unpacks the 64-bit nibble state into a 16-byte SIMD vector `[tile_at(0..16)]`
    /// and counts mismatched tiles against GOAL_BOARD via SIMD128 `u8x16_eq`.
    #[inline]
    pub fn misplaced_count_simd(self) -> u32 {
        let lo = self.0;
        let hi = self.0 >> 4;
        let mut bytes = [0u8; 16];
        for i in 0..8 {
            bytes[i * 2] = ((lo >> (i * 8)) & 0xF) as u8;
            bytes[i * 2 + 1] = ((hi >> (i * 8)) & 0xF) as u8;
        }
        let goal_bytes: [u8; 16] = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 0];
        unsafe {
            let vb = v128_load(bytes.as_ptr() as *const v128);
            let vg = v128_load(goal_bytes.as_ptr() as *const v128);
            let eq = u8x16_eq(vb, vg);
            let mask = u8x16_bitmask(eq) as u32;
            16 - mask.count_ones()
        }
    }

    pub fn extract_tile_positions(self) -> [u8; 16] {
        let mut pos_of = [0u8; 16];
        for pos in 0..16u8 {
            let t = self.tile_at(pos);
            pos_of[t as usize] = pos;
        }
        pos_of
    }
}
