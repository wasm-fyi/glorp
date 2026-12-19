//! Khronos ASTC 4x4 partition hash selection (Section C.2.21)

#[inline]
fn hash52(mut p: u32) -> u32 {
    p ^= p >> 15;
    p = p.wrapping_mul(0xEEDE0891);
    p ^= p >> 5;
    p = p.wrapping_add(p << 16);
    p ^= p >> 7;
    p ^= p >> 3;
    p ^= p << 6;
    p ^= p >> 17;
    p
}

pub fn select_partition_4x4(mut seed: u32, mut x: u32, mut y: u32, partition_count: u32) -> u8 {
    if partition_count <= 1 {
        return 0;
    }
    // Scale 4x4 coords to ASTC small-block canonical coordinates
    x *= 3;
    y *= 3;

    seed = seed.wrapping_add((partition_count - 1) * 1024);
    let rnum = hash52(seed);
    let mut seed1 = rnum & 0xF;
    let mut seed2 = (rnum >> 4) & 0xF;
    let mut seed3 = (rnum >> 8) & 0xF;
    let mut seed4 = (rnum >> 12) & 0xF;
    let mut seed5 = (rnum >> 16) & 0xF;
    let mut seed6 = (rnum >> 20) & 0xF;
    let mut seed7 = (rnum >> 24) & 0xF;
    let mut seed8 = (rnum >> 28) & 0xF;
    let mut seed9 = (rnum >> 18) & 0xF;
    let mut seed10 = (rnum >> 22) & 0xF;

    seed1 = seed1.wrapping_mul(seed1);
    seed2 = seed2.wrapping_mul(seed2);
    seed3 = seed3.wrapping_mul(seed3);
    seed4 = seed4.wrapping_mul(seed4);
    seed5 = seed5.wrapping_mul(seed5);
    seed6 = seed6.wrapping_mul(seed6);
    seed7 = seed7.wrapping_mul(seed7);
    seed8 = seed8.wrapping_mul(seed8);
    seed9 = seed9.wrapping_mul(seed9);
    seed10 = seed10.wrapping_mul(seed10);

    let (sh1, sh2) = if (seed & 1) != 0 {
        (if (seed & 2) != 0 { 4 } else { 5 }, if partition_count == 3 { 6 } else { 5 })
    } else {
        (if partition_count == 3 { 6 } else { 5 }, if (seed & 2) != 0 { 4 } else { 5 })
    };
    let sh3 = if (seed & 0x10) != 0 { sh1 } else { sh2 };

    seed1 >>= sh1;
    seed2 >>= sh2;
    seed3 >>= sh1;
    seed4 >>= sh2;
    seed5 >>= sh1;
    seed6 >>= sh2;
    seed7 >>= sh1;
    seed8 >>= sh2;
    seed9 >>= sh3;
    seed10 >>= sh3;

    let mut a = seed1 * x + seed2 * y + (rnum >> 14);
    let mut b = seed3 * x + seed4 * y + (rnum >> 10);
    let mut c = seed5 * x + seed6 * y + (rnum >> 6);
    let mut d = seed7 * x + seed8 * y + (rnum >> 2);
    let _ = (seed9, seed10);

    a &= 0x3F;
    b &= 0x3F;
    c &= 0x3F;
    d &= 0x3F;

    if partition_count < 4 {
        d = 0;
    }
    if partition_count < 3 {
        c = 0;
    }

    if a >= b && a >= c && a >= d {
        0
    } else if b >= c && b >= d {
        1
    } else if c >= d {
        2
    } else {
        3
    }
}

pub fn build_partition_table_4x4(seed: u32, partition_count: u32) -> [u8; 16] {
    let mut out = [0u8; 16];
    for y in 0..4u32 {
        for x in 0..4u32 {
            out[(y * 4 + x) as usize] = select_partition_4x4(seed, x, y, partition_count);
        }
    }
    out
}
