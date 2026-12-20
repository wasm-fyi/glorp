#![no_std]

mod aabb;
mod quadtree;

use core::cell::UnsafeCell;
use core::panic::PanicInfo;
use xxhash_rust::xxh64::Xxh64;

use crate::aabb::Aabb2;
use crate::quadtree::{LooseQuadtree, MAX_BODIES, WORLD_HALF};

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

struct StateCell<T>(UnsafeCell<T>);
unsafe impl<T> Sync for StateCell<T> {}

static TREE: StateCell<LooseQuadtree> = StateCell(UnsafeCell::new(LooseQuadtree::new()));

#[inline(always)]
fn splitmix64(s: &mut u64) -> u64 {
    *s = s.wrapping_add(0x9e3779b97f4a7c15);
    let mut z = *s;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d049bb133111eb);
    z ^ (z >> 31)
}

#[inline(always)]
fn rand_f32(s: &mut u64, lo: f32, hi: f32) -> f32 {
    let u = (splitmix64(s) >> 40) as f32 * (1.0 / 16777216.0);
    lo + (hi - lo) * u
}

#[inline(always)]
fn hash_f32(h: &mut Xxh64, v: f32, scale: f32) {
    let s = v * scale;
    let q = (if s >= 0.0 { s + 0.5 } else { s - 0.5 }) as i64;
    h.update(&q.to_le_bytes());
}

fn verify_exact_recall(qt: &mut LooseQuadtree) -> bool {
    let n = qt.body_count;
    let mut brute_pairs = 0usize;
    let mut brute_xor = 0u64;
    for i in 0..n {
        for j in (i + 1)..n {
            if qt.bodies[i].aabb.overlaps(&qt.bodies[j].aabb) {
                brute_pairs += 1;
                brute_xor ^= ((i as u64) << 16) | (j as u64);
            }
        }
    }

    let mut qt_xor = 0u64;
    let qt_pairs = qt.collect_all_pairs(|i, j| {
        qt_xor ^= ((i as u64) << 16) | (j as u64);
    });

    qt_pairs == brute_pairs && qt_xor == brute_xor && qt.verify_loose_invariant()
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let qt = unsafe { &mut *TREE.0.get() };
    let mut rng = 0xD1B54A32D192ED03u64;

    qt.body_count = MAX_BODIES;
    for i in 0..MAX_BODIES {
        let tier = i % 16;
        let (hx, hy) = if tier == 0 {
            (rand_f32(&mut rng, 8.0, 14.0), rand_f32(&mut rng, 6.0, 12.0))
        } else if tier < 5 {
            (rand_f32(&mut rng, 2.5, 5.5), rand_f32(&mut rng, 2.5, 5.5))
        } else {
            (rand_f32(&mut rng, 0.5, 1.8), rand_f32(&mut rng, 0.5, 1.8))
        };
        let bound = WORLD_HALF - hx.max(hy) - 1.0;
        qt.bodies[i].aabb = Aabb2 {
            cx: rand_f32(&mut rng, -bound, bound),
            cy: rand_f32(&mut rng, -bound, bound),
            hx,
            hy,
        };
        qt.bodies[i].vx = rand_f32(&mut rng, -28.0, 28.0);
        qt.bodies[i].vy = rand_f32(&mut rng, -28.0, 28.0);
        qt.bodies[i].mass = hx * hy * 4.0;
    }

    let mut hasher = Xxh64::new(0x9E3779B97F4A7C15);
    let mut hit_buf = [0u16; 64];
    let mut pair_buf = [(0u16, 0u16); 2048];
    let dt = 1.0f32 / 60.0;

    for frame in 0..45u32 {
        qt.rebuild();

        // Exact cross-check against O(N^2) brute force on key frames
        if frame == 0 || frame == 15 || frame == 30 || frame == 44 {
            if !verify_exact_recall(qt) {
                return 0xDEAD000400000001u64;
            }
        }

        let mut npairs = 0usize;
        let total_pairs = qt.collect_all_pairs(|i, j| {
            if npairs < pair_buf.len() {
                pair_buf[npairs] = (i as u16, j as u16);
                npairs += 1;
            }
        });
        hasher.update(&(total_pairs as u64).to_le_bytes());

        // Resolve AABB overlaps with simple elastic impulse response
        for p in 0..npairs {
            let (iu, ju) = (pair_buf[p].0 as usize, pair_buf[p].1 as usize);
            let a = qt.bodies[iu].aabb;
            let b = qt.bodies[ju].aabb;
            let ox = (a.hx + b.hx) - libm::fabsf(a.cx - b.cx);
            let oy = (a.hy + b.hy) - libm::fabsf(a.cy - b.cy);
            if ox > 0.0 && oy > 0.0 {
                let (nx, ny) = if ox < oy {
                    (if a.cx < b.cx { -1.0 } else { 1.0 }, 0.0)
                } else {
                    (0.0, if a.cy < b.cy { -1.0 } else { 1.0 })
                };
                let rvx = qt.bodies[iu].vx - qt.bodies[ju].vx;
                let rvy = qt.bodies[iu].vy - qt.bodies[ju].vy;
                let vn = rvx * nx + rvy * ny;
                if vn < 0.0 {
                    let inv_ma = 1.0 / qt.bodies[iu].mass;
                    let inv_mb = 1.0 / qt.bodies[ju].mass;
                    let j_imp = -1.75 * vn / (inv_ma + inv_mb);
                    qt.bodies[iu].vx += j_imp * inv_ma * nx;
                    qt.bodies[iu].vy += j_imp * inv_ma * ny;
                    qt.bodies[ju].vx -= j_imp * inv_mb * nx;
                    qt.bodies[ju].vy -= j_imp * inv_mb * ny;
                }
            }
        }

        // Region & raycast broadphase queries
        for q in 0..24u32 {
            let ang = (frame as f32) * 0.13 + (q as f32) * 0.261799;
            let qbox = Aabb2 {
                cx: 65.0 * libm::cosf(ang),
                cy: 65.0 * libm::sinf(ang),
                hx: 14.0,
                hy: 14.0,
            };
            let hcnt = qt.query_aabb(&qbox, &mut hit_buf);
            hasher.update(&(hcnt as u64).to_le_bytes());

            let (rid, rt) = qt.raycast_closest(
                -110.0,
                -80.0 + (q as f32) * 7.0,
                libm::cosf(0.35 + (q as f32) * 0.02),
                libm::sinf(0.35 + (q as f32) * 0.02),
                240.0,
            );
            hasher.update(&(rid as i64).to_le_bytes());
            hash_f32(&mut hasher, rt, 1000.0);
        }

        // Integrate positions & bounce off world bounds
        for i in 0..MAX_BODIES {
            let b = &mut qt.bodies[i];
            b.aabb.cx += b.vx * dt;
            b.aabb.cy += b.vy * dt;
            let max_x = WORLD_HALF - b.aabb.hx;
            let max_y = WORLD_HALF - b.aabb.hy;
            if b.aabb.cx > max_x {
                b.aabb.cx = max_x;
                b.vx = -libm::fabsf(b.vx);
            } else if b.aabb.cx < -max_x {
                b.aabb.cx = -max_x;
                b.vx = libm::fabsf(b.vx);
            }
            if b.aabb.cy > max_y {
                b.aabb.cy = max_y;
                b.vy = -libm::fabsf(b.vy);
            } else if b.aabb.cy < -max_y {
                b.aabb.cy = -max_y;
                b.vy = libm::fabsf(b.vy);
            }
        }
    }

    for i in (0..MAX_BODIES).step_by(4) {
        hash_f32(&mut hasher, qt.bodies[i].aabb.cx, 1000.0);
        hash_f32(&mut hasher, qt.bodies[i].aabb.cy, 1000.0);
    }

    hasher.digest()
}
