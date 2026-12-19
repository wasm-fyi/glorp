use core::arch::wasm32::*;

/// All 10 winning 4-in-a-row masks on a 2D 4x4 board (bit `y * 4 + x`).
pub const LINES_4X4: [u16; 10] = [
    0x000F, 0x00F0, 0x0F00, 0xF000, // rows
    0x1111, 0x2222, 0x4444, 0x8888, // cols
    0x8421, 0x1248,                 // diagonals
];

/// D4 dihedral group permutations on 16 squares (`y * 4 + x`).
/// `D4_PERM[g][idx]` gives the destination index for cell `idx` under symmetry `g`.
pub const D4_PERM: [[u8; 16]; 8] = build_d4_perms();

const fn build_d4_perms() -> [[u8; 16]; 8] {
    let mut perms = [[0u8; 16]; 8];
    let mut g = 0;
    while g < 8 {
        let mut y = 0;
        while y < 4 {
            let mut x = 0;
            while x < 4 {
                let (nx, ny) = match g {
                    0 => (x, y),             // identity
                    1 => (3 - y, x),         // rot 90
                    2 => (3 - x, 3 - y),     // rot 180
                    3 => (y, 3 - x),         // rot 270
                    4 => (3 - x, y),         // flip horizontal
                    5 => (x, 3 - y),         // flip vertical
                    6 => (y, x),             // transpose
                    _ => (3 - y, 3 - x),     // anti-transpose
                };
                perms[g][y * 4 + x] = (ny * 4 + nx) as u8;
                x += 1;
            }
            y += 1;
        }
        g += 1;
    }
    perms
}

/// Computes the canonical 16-byte board key and `(x_mask, o_mask)` across all 8 D4 symmetries,
/// using Wasm 3.0 `i8x16_relaxed_swizzle` to permute the 16-cell board vector in one instruction.
#[inline]
pub fn canonicalize_4x4(x_mask: u16, o_mask: u16) -> u32 {
    let mut board = [0i8; 16];
    let mut i = 0;
    while i < 16 {
        let bit = 1u16 << i;
        if (x_mask & bit) != 0 {
            board[i] = 1;
        } else if (o_mask & bit) != 0 {
            board[i] = 2;
        }
        i += 1;
    }

    let v_board = unsafe { v128_load(board.as_ptr() as *const v128) };
    let mut best_packed = u32::MAX;

    for g in 0..8 {
        let v_perm = unsafe { v128_load(D4_PERM[g].as_ptr() as *const v128) };
        let transformed = i8x16_relaxed_swizzle(v_board, v_perm);

        // Extract bitmasks for X (== 1) and O (== 2) via SIMD comparisons + bitmask
        let mask_x = i8x16_bitmask(i8x16_eq(transformed, i8x16_splat(1))) as u32;
        let mask_o = i8x16_bitmask(i8x16_eq(transformed, i8x16_splat(2))) as u32;
        let packed = (mask_x << 16) | mask_o;
        if packed < best_packed {
            best_packed = packed;
        }
    }
    best_packed
}

/// Applies D4 symmetry `g` (0..8) to a 64-bit 4x4x4 Qubic bitmask (`z * 16 + y * 4 + x`).
#[inline]
pub fn transform_qubic_mask(mask: u64, g: usize) -> u64 {
    if g == 0 || mask == 0 {
        return mask;
    }
    let perm = &D4_PERM[g];
    let mut out = 0u64;
    for z in 0..4usize {
        let layer = ((mask >> (z * 16)) & 0xFFFF) as u16;
        if layer == 0 {
            continue;
        }
        let mut t_layer = 0u64;
        let mut bits = layer;
        while bits != 0 {
            let idx = bits.trailing_zeros() as usize;
            bits &= bits - 1;
            t_layer |= 1u64 << perm[idx];
        }
        out |= t_layer << (z * 16);
    }
    out
}

/// Canonicalizes a 4x4x4 Qubic state `(x_mask, o_mask)` under the D4 symmetry group
/// acting simultaneously on all 4 horizontal layers, returning a deterministic 128-bit key.
#[inline]
pub fn canonicalize_qubic(x_mask: u64, o_mask: u64) -> (u64, u64) {
    let mut best = (x_mask, o_mask);
    for g in 1..8 {
        let tx = transform_qubic_mask(x_mask, g);
        let to = transform_qubic_mask(o_mask, g);
        if (tx, to) < best {
            best = (tx, to);
        }
    }
    best
}

/// Builds all 76 winning 4-in-a-row bitmasks for 3D 4x4x4 Qubic (`z * 16 + y * 4 + x`).
pub const LINES_QUBIC: [u64; 76] = build_qubic_lines();

const fn bit3(x: usize, y: usize, z: usize) -> u64 {
    1u64 << (z * 16 + y * 4 + x)
}

const fn build_qubic_lines() -> [u64; 76] {
    let mut lines = [0u64; 76];
    let mut idx = 0;

    // 16 rows along X
    let mut z = 0;
    while z < 4 {
        let mut y = 0;
        while y < 4 {
            lines[idx] = bit3(0, y, z) | bit3(1, y, z) | bit3(2, y, z) | bit3(3, y, z);
            idx += 1;
            y += 1;
        }
        z += 1;
    }

    // 16 cols along Y
    z = 0;
    while z < 4 {
        let mut x = 0;
        while x < 4 {
            lines[idx] = bit3(x, 0, z) | bit3(x, 1, z) | bit3(x, 2, z) | bit3(x, 3, z);
            idx += 1;
            x += 1;
        }
        z += 1;
    }

    // 16 pillars along Z
    let mut y = 0;
    while y < 4 {
        let mut x = 0;
        while x < 4 {
            lines[idx] = bit3(x, y, 0) | bit3(x, y, 1) | bit3(x, y, 2) | bit3(x, y, 3);
            idx += 1;
            x += 1;
        }
        y += 1;
    }

    // 8 XY planar diagonals
    z = 0;
    while z < 4 {
        lines[idx] = bit3(0, 0, z) | bit3(1, 1, z) | bit3(2, 2, z) | bit3(3, 3, z);
        idx += 1;
        lines[idx] = bit3(3, 0, z) | bit3(2, 1, z) | bit3(1, 2, z) | bit3(0, 3, z);
        idx += 1;
        z += 1;
    }

    // 8 XZ planar diagonals
    y = 0;
    while y < 4 {
        lines[idx] = bit3(0, y, 0) | bit3(1, y, 1) | bit3(2, y, 2) | bit3(3, y, 3);
        idx += 1;
        lines[idx] = bit3(3, y, 0) | bit3(2, y, 1) | bit3(1, y, 2) | bit3(0, y, 3);
        idx += 1;
        y += 1;
    }

    // 8 YZ planar diagonals
    let mut x = 0;
    while x < 4 {
        lines[idx] = bit3(x, 0, 0) | bit3(x, 1, 1) | bit3(x, 2, 2) | bit3(x, 3, 3);
        idx += 1;
        lines[idx] = bit3(x, 3, 0) | bit3(x, 2, 1) | bit3(x, 1, 2) | bit3(x, 0, 3);
        idx += 1;
        x += 1;
    }

    // 4 main 3D space diagonals
    lines[idx] = bit3(0, 0, 0) | bit3(1, 1, 1) | bit3(2, 2, 2) | bit3(3, 3, 3);
    idx += 1;
    lines[idx] = bit3(3, 0, 0) | bit3(2, 1, 1) | bit3(1, 2, 2) | bit3(0, 3, 3);
    idx += 1;
    lines[idx] = bit3(0, 3, 0) | bit3(1, 2, 1) | bit3(2, 1, 2) | bit3(3, 0, 3);
    idx += 1;
    lines[idx] = bit3(3, 3, 0) | bit3(2, 2, 1) | bit3(1, 1, 2) | bit3(0, 0, 3);

    lines
}
