#![no_std]

mod edt;

use core::panic::PanicInfo;
use edt::{brute_force_edt, meijster_edt};
use xxhash_rust::xxh64::xxh64;

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    loop {}
}

const W: usize = 128;
const H: usize = 128;
const N: usize = W * H;

const VERIFY_W: usize = 24;
const VERIFY_H: usize = 24;
const VERIFY_N: usize = VERIFY_W * VERIFY_H;

struct Workspace {
    mask: [u8; N],
    g_col: [i32; N],
    dt_sq: [i32; N],
    s_stack: [i32; W],
    t_stack: [i32; W],
    dt_bytes: [u8; N * 4],
    bf_sq: [i32; VERIFY_N],
}

static mut WORK: Workspace = Workspace {
    mask: [0u8; N],
    g_col: [0i32; N],
    dt_sq: [0i32; N],
    s_stack: [0i32; W],
    t_stack: [0i32; W],
    dt_bytes: [0u8; N * 4],
    bf_sq: [0i32; VERIFY_N],
};

fn build_shape_mask(mask: &mut [u8; N], variant: u32) {
    // 1 = foreground interior (distance > 0), 0 = contour/background seeds
    for y in 0..H {
        for x in 0..W {
            let xi = x as i32;
            let yi = y as i32;
            let dx = xi - 64;
            let dy = yi - 64;
            let r2 = dx * dx + dy * dy;

            let val = match variant {
                0 => {
                    // Annulus + diagonal bars + corner squares + punched holes
                    let in_ring = r2 <= 54 * 54 && r2 >= 16 * 16;
                    let diag = (xi - yi).abs() <= 4 && xi > 18 && xi < 110;
                    let box1 = xi >= 12 && xi <= 36 && yi >= 12 && yi <= 36;
                    let hole = (xi - 24) * (xi - 24) + (yi - 24) * (yi - 24) <= 25;
                    let box2 = xi >= 88 && xi <= 116 && yi >= 88 && yi <= 116;
                    if (in_ring || diag || (box1 && !hole) || box2)
                        && !((xi - 80) * (xi - 80) + (yi - 44) * (yi - 44) <= 49)
                    {
                        1
                    } else {
                        0
                    }
                }
                1 => {
                    // Inverted Voronoi-like seed grid: distance from scattered contour points
                    let mut is_seed = false;
                    let mut s = 0x9E37_79B9u32;
                    for _ in 0..42 {
                        s = s.wrapping_mul(1664525).wrapping_add(1013904223);
                        let sx = ((s >> 16) % (W as u32)) as i32;
                        s = s.wrapping_mul(1664525).wrapping_add(1013904223);
                        let sy = ((s >> 16) % (H as u32)) as i32;
                        if xi == sx && yi == sy {
                            is_seed = true;
                        }
                    }
                    if is_seed { 0 } else { 1 }
                }
                _ => {
                    // Labyrinth / striped corridor mask
                    let border = x < 4 || x >= W - 4 || y < 4 || y >= H - 4;
                    let wall1 = (y % 20 == 10) && (x > 8 && x < W - 16);
                    let wall2 = (x % 24 == 12) && (y > 14 && y < H - 10) && (y % 20 != 0);
                    if border || wall1 || wall2 { 0 } else { 1 }
                }
            };
            mask[y * W + x] = val;
        }
    }
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let ws = unsafe { &mut *core::ptr::addr_of_mut!(WORK) };

    // 1. Exactness self-check on a 24x24 mask against brute-force Euclidean distance
    for y in 0..VERIFY_H {
        for x in 0..VERIFY_W {
            let v = if ((x * 7 + y * 13) % 19 == 0) || (x == 0 && y == 0) || (x == 12 && y == 15) {
                0
            } else {
                1
            };
            ws.mask[y * VERIFY_W + x] = v;
        }
    }
    meijster_edt(
        &ws.mask[..VERIFY_N],
        VERIFY_W,
        VERIFY_H,
        &mut ws.g_col[..VERIFY_N],
        &mut ws.dt_sq[..VERIFY_N],
        &mut ws.s_stack[..VERIFY_W],
        &mut ws.t_stack[..VERIFY_W],
    );
    brute_force_edt(&ws.mask[..VERIFY_N], VERIFY_W, VERIFY_H, &mut ws.bf_sq);
    let mut mismatch_cnt: u64 = 0;
    for i in 0..VERIFY_N {
        if ws.dt_sq[i] != ws.bf_sq[i] {
            mismatch_cnt += 1;
        }
    }

    // 2. Run Meijster EDT across 3 procedural 128x128 masks + compute ridge / skeleton stats
    let mut hash_acc: u64 = 0x517C_C1B7_2722_0A95u64 ^ mismatch_cnt;
    let mut max_d2_sum: u64 = 0;
    let mut ridge_count: u64 = 0;

    for variant in 0..3u32 {
        build_shape_mask(&mut ws.mask, variant);
        meijster_edt(
            &ws.mask,
            W,
            H,
            &mut ws.g_col,
            &mut ws.dt_sq,
            &mut ws.s_stack,
            &mut ws.t_stack,
        );

        let mut local_max: i32 = 0;
        for y in 1..(H - 1) {
            for x in 1..(W - 1) {
                let idx = y * W + x;
                let c = ws.dt_sq[idx];
                if c > local_max {
                    local_max = c;
                }
                // Local distance ridge (medial-axis candidate)
                if c > 0
                    && c >= ws.dt_sq[idx - 1]
                    && c >= ws.dt_sq[idx + 1]
                    && c >= ws.dt_sq[idx - W]
                    && c >= ws.dt_sq[idx + W]
                {
                    ridge_count += 1;
                }
            }
        }
        max_d2_sum = max_d2_sum.wrapping_add(local_max as u64);

        for (i, &d) in ws.dt_sq.iter().enumerate() {
            let b = d.to_le_bytes();
            let off = i * 4;
            ws.dt_bytes[off] = b[0];
            ws.dt_bytes[off + 1] = b[1];
            ws.dt_bytes[off + 2] = b[2];
            ws.dt_bytes[off + 3] = b[3];
        }
        hash_acc = xxh64(&ws.dt_bytes, hash_acc);
    }

    hash_acc ^ max_d2_sum.wrapping_mul(0x9E37_79B9_7F4A_7C15) ^ (ridge_count << 17)
}
