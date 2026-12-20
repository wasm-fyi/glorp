#![no_std]

use core::panic::PanicInfo;
use robust::{orient2d, Coord};

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

#[inline(always)]
fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e37_79b9_7f4a_7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
    z ^ (z >> 31)
}

#[inline(always)]
fn rand_range(state: &mut u64, lo: f64, hi: f64) -> f64 {
    let u = (splitmix64(state) >> 11) as f64 * (1.0 / 9007199254740992.0);
    lo + (hi - lo) * u
}

#[inline(always)]
fn fnv_u64(mut h: u64, v: u64) -> u64 {
    h ^= v;
    h.wrapping_mul(1099511628211)
}

#[inline(always)]
fn is_left(ax: f64, ay: f64, bx: f64, by: f64, px: f64, py: f64) -> f64 {
    orient2d(
        Coord { x: ax, y: ay },
        Coord { x: bx, y: by },
        Coord { x: px, y: py },
    )
}

#[inline(always)]
fn on_segment(ax: f64, ay: f64, bx: f64, by: f64, px: f64, py: f64) -> bool {
    let min_x = if ax < bx { ax } else { bx };
    let max_x = if ax > bx { ax } else { bx };
    let min_y = if ay < by { ay } else { by };
    let max_y = if ay > by { ay } else { by };
    px >= min_x && px <= max_x && py >= min_y && py <= max_y
}

/// Dan Sunday signed winding-number test over a flat packed XY vertex ring array.
/// `ring` has length `2 * (n + 1)` with closing vertex `ring[2*n..] == ring[0..2]`,
/// or `2 * n` open vertices (handled cleanly by wrapping).
/// Returns `(winding_number, on_boundary)`.
fn winding_number_flat(ring: &[f64], px: f64, py: f64) -> (i32, bool) {
    let n = ring.len() / 2;
    if n < 3 {
        return (0, false);
    }
    let mut wn: i32 = 0;
    let mut boundary = false;

    let mut i = 0usize;
    while i < n {
        let j = if i + 1 < n { i + 1 } else { 0 };
        let ax = ring[i * 2];
        let ay = ring[i * 2 + 1];
        let bx = ring[j * 2];
        let by = ring[j * 2 + 1];

        let side = is_left(ax, ay, bx, by, px, py);
        if side == 0.0 && on_segment(ax, ay, bx, by, px, py) {
            boundary = true;
        }

        if ay <= py {
            if by > py && side > 0.0 {
                wn += 1;
            }
        } else if by <= py && side < 0.0 {
            wn -= 1;
        }
        i += 1;
    }
    (wn, boundary)
}

#[inline]
fn sin_approx(mut x: f64) -> f64 {
    const PI: f64 = core::f64::consts::PI;
    const TWO_PI: f64 = core::f64::consts::TAU;
    let k = (x / TWO_PI) as i64;
    x -= (k as f64) * TWO_PI;
    if x > PI {
        x -= TWO_PI;
    } else if x < -PI {
        x += TWO_PI;
    }
    if x > PI * 0.5 {
        x = PI - x;
    } else if x < -PI * 0.5 {
        x = -PI - x;
    }
    let x2 = x * x;
    let mut term = x;
    let mut sum = x;
    let mut i = 1;
    while i <= 8 {
        term *= -x2 / ((2 * i) * (2 * i + 1)) as f64;
        sum += term;
        i += 1;
    }
    sum
}

#[inline]
fn cos_approx(x: f64) -> f64 {
    sin_approx(x + core::f64::consts::FRAC_PI_2)
}

fn eval_query_batch(ring: &[f64], rng: &mut u64, lo: f64, hi: f64, count: usize) -> u64 {
    let mut h: u64 = 14695981039346656037;
    let mut nonzero_cnt: u64 = 0;
    let mut odd_cnt: u64 = 0;
    let mut boundary_cnt: u64 = 0;
    let mut wn_sum: i64 = 0;

    let mut q = 0usize;
    while q < count {
        let px = rand_range(rng, lo, hi);
        let py = rand_range(rng, lo, hi);
        let (wn, on_b) = winding_number_flat(ring, px, py);
        if wn != 0 {
            nonzero_cnt += 1;
        }
        if (wn & 1) != 0 {
            odd_cnt += 1;
        }
        if on_b {
            boundary_cnt += 1;
        }
        wn_sum += wn as i64;
        h = fnv_u64(h, (wn as i64) as u64);
        q += 1;
    }

    h = fnv_u64(h, nonzero_cnt);
    h = fnv_u64(h, odd_cnt);
    h = fnv_u64(h, boundary_cnt);
    fnv_u64(h, wn_sum as u64)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut rng: u64 = 0xDA45_07DA_91B2_0004;
    let mut acc: u64 = 14695981039346656037;

    // 1. Self-intersecting double-wound star (7/2 heptagram + inner core wn=2)
    let mut heptagram = [0.0f64; 14 * 2];
    let mut i = 0usize;
    while i < 14 {
        let ang = (i as f64) * 3.0 * core::f64::consts::TAU / 7.0;
        let r = if i < 7 { 10.0 } else { 5.5 };
        heptagram[i * 2] = r * cos_approx(ang);
        heptagram[i * 2 + 1] = r * sin_approx(ang);
        i += 1;
    }
    // Verify center origin has winding number >= 2 (strictly multi-wound interior)
    let (wn_center, _) = winding_number_flat(&heptagram, 0.0, 0.0);
    if wn_center < 2 {
        return 0xDEAD0001;
    }
    acc = fnv_u64(acc, wn_center as u64);
    acc = fnv_u64(acc, eval_query_batch(&heptagram, &mut rng, -12.0, 12.0, 600));

    // 2. Self-intersecting figure-8 / bowtie with opposite winding lobes (+1 and -1)
    let bowtie: [f64; 8] = [
        -10.0, -5.0,
        10.0, 5.0,
        10.0, -5.0,
        -10.0, 5.0,
    ];
    let (wn_left, _) = winding_number_flat(&bowtie, -8.5, 0.0);
    let (wn_right, _) = winding_number_flat(&bowtie, 8.5, 0.0);
    if wn_left != 1 || wn_right != -1 {
        return 0xDEAD0002;
    }
    // Exact boundary/crossing test at the bowtie pinch point (0, 0)
    let (_, on_edge) = winding_number_flat(&bowtie, 0.0, 0.0);
    if !on_edge {
        return 0xDEAD0003;
    }
    acc = fnv_u64(acc, eval_query_batch(&bowtie, &mut rng, -11.5, 11.5, 500));

    // 3. High-vertex-count non-convex spiral/starburst ring (256 vertices = 512 packed f64s)
    let mut spiral = [0.0f64; 256 * 2];
    let mut k = 0usize;
    while k < 256 {
        let th = (k as f64) * core::f64::consts::TAU / 128.0;
        let rad = 2.0 + (k as f64) * 0.04 + 1.4 * sin_approx(th * 5.0);
        spiral[k * 2] = rad * cos_approx(th);
        spiral[k * 2 + 1] = rad * sin_approx(th);
        k += 1;
    }
    acc = fnv_u64(acc, eval_query_batch(&spiral, &mut rng, -15.0, 15.0, 800));

    // 4. Adversarial near-collinear diamond with exact horizontal/vertical vertices
    let adv_poly: [f64; 16] = [
        0.0, 0.0,
        10.0, 0.0,
        10.0 + 1e-12, 5.0,
        10.0, 10.0,
        5.0, 10.0,
        5.0, 5.0,
        0.0, 10.0,
        -1e-12, 5.0,
    ];
    let (wn_adv_in, _) = winding_number_flat(&adv_poly, 2.0, 3.0);
    let (wn_adv_out, _) = winding_number_flat(&adv_poly, 10.0 + 2e-12, 5.0);
    if wn_adv_in != 1 || wn_adv_out != 0 {
        return 0xDEAD0004;
    }
    acc = fnv_u64(acc, eval_query_batch(&adv_poly, &mut rng, -1.0, 11.0, 400));

    acc
}
