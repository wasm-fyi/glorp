#![no_std]

mod sat;

use core::panic::PanicInfo;
use sat::{
    make_obb, sat_obb_15axis_scalar, sat_obb_15axis_simd, Obb, ObbPacket4,
};

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

#[inline(always)]
fn fnv1a64(h: u64, v: u64) -> u64 {
    (h ^ v).wrapping_mul(1099511628211)
}

const QUERY_COUNT: usize = 64;
const CANDIDATE_PACKETS: usize = 32; // 128 candidate OBBs per query -> 8,192 15-axis tests

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut rng = 0x5A70_BB15_DEAD_BEEFu64;

    // Fixed-size stack/static-friendly buffers (no heap required)
    let mut queries = [Obb {
        center: glam::Vec3::ZERO,
        axes: glam::Mat3::IDENTITY,
        half: glam::Vec3::ONE,
    }; QUERY_COUNT];
    for q in &mut queries {
        *q = make_obb(&mut rng, 4.5);
    }

    let mut candidate_obbs = [Obb {
        center: glam::Vec3::ZERO,
        axes: glam::Mat3::IDENTITY,
        half: glam::Vec3::ONE,
    }; CANDIDATE_PACKETS * 4];
    for c in &mut candidate_obbs {
        *c = make_obb(&mut rng, 4.5);
    }

    let mut packets: [ObbPacket4; CANDIDATE_PACKETS] = core::array::from_fn(|p| {
        let base = p * 4;
        ObbPacket4::from_obbs(&[
            candidate_obbs[base],
            candidate_obbs[base + 1],
            candidate_obbs[base + 2],
            candidate_obbs[base + 3],
        ])
    });
    // Reference mutably once to keep packets cleanly pinned in memory
    let _ = &mut packets;

    let mut hash = 14695981039346656037u64;
    let mut overlap_count = 0u32;
    let mut axis_hist = [0u32; 15];

    for (qi, q) in queries.iter().enumerate() {
        for (pi, pkt) in packets.iter().enumerate() {
            let res = sat_obb_15axis_simd(q, pkt);

            // Cross-check the first packet of the first 8 queries against scalar 15-axis SAT
            if qi < 8 && pi == 0 {
                for lane in 0..4 {
                    let simd_hit = ((res.overlap_mask >> lane) & 1) != 0;
                    let scalar_hit = sat_obb_15axis_scalar(q, &candidate_obbs[lane]);
                    if simd_hit != scalar_hit {
                        return 0xBAD5A701;
                    }
                }
            }

            overlap_count = overlap_count.wrapping_add(res.overlap_mask.count_ones());
            hash = fnv1a64(hash, res.overlap_mask as u64);

            for lane in 0..4 {
                let ax = res.best_axis[lane];
                if (0..15).contains(&ax) {
                    axis_hist[ax as usize] += 1;
                }
                // Quantize margin with saturating float-to-int conversion (exercises Wasm2 trunc_sat)
                let qm = libm::roundf(res.min_margin[lane] * 1024.0) as i32;
                hash = fnv1a64(hash, ((ax as u32 as u64) << 32) | (qm as u32 as u64));
            }
        }
    }

    hash = fnv1a64(hash, overlap_count as u64);
    for &cnt in &axis_hist {
        hash = fnv1a64(hash, cnt as u64);
    }
    hash
}
