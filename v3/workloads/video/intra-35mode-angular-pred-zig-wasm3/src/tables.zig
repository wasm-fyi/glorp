pub const NUM_MODES: usize = 35;
pub const MAX_BLK: usize = 32;
pub const REF_LEN: usize = MAX_BLK * 2 + 1;

// ITU-T H.265 Table 8-4: intraPredAngle for modes 0..34
pub const INTRA_PRED_ANGLE = [NUM_MODES]i32{
    0,   0, // Planar (0), DC (1)
    32,  26,  21,  17,  13,  9,   5,   2,   0,  -2,  -5,  -9, -13, -17, -21, -26,
    -32, -26, -21, -17, -13, -9,  -5,  -2,  0,   2,   5,   9,  13,  17,  21,  26,  32,
};

// ITU-T H.265 Table 8-5: invAngle = round(256 * 32 / |angle|) for modes 11..25 (negative angles)
pub const INV_ANGLE = [NUM_MODES]i32{
    0,    0,
    0,    0,    0,    0,    0,    0,    0,    0,    0,
    4096, 1638, 910,  630,  482,  390,  315,  256,
    315,  390,  482,  630,  910,  1638, 4096, 0,
    0,    0,    0,    0,    0,    0,    0,    0,
};

// Minimum |mode - 10| and |mode - 26| threshold for 3-tap reference smoothing by log2(N)-2 (4x4..32x32)
pub const SMOOTH_THRESH = [4]i32{ 10, 7, 1, 0 };

pub inline fn clipU8(v: i32) u8 {
    if (v < 0) return 0;
    if (v > 255) return 255;
    return @intCast(v);
}
