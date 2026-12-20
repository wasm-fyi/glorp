#![no_std]

mod solver;

use core::panic::PanicInfo;
use solver::{AllenCahnGrid, GRID_LEN};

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
fn fnv1a64_u64(mut h: u64, v: u64) -> u64 {
    h ^= v;
    h.wrapping_mul(1099511628211)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let eps = 1.6;
    let dt = 0.12;
    let mut grid = AllenCahnGrid::new(eps, dt);

    // 1. Curvature-driven circular grain shrinkage check
    grid.init_circular_grain(18.0, eps);
    let e0 = grid.free_energy();
    let a0 = grid.positive_area();

    for _ in 0..45 {
        grid.step();
    }

    let e1 = grid.free_energy();
    let a1 = grid.positive_area();
    if !(e1 < e0 && a1 < a0 && a1 > 100.0) {
        return 0xDEAD_A11E_0000_0001;
    }

    let mut checksum: u64 = 14695981039346656037;
    checksum = fnv1a64_u64(checksum, e1.to_bits());
    checksum = fnv1a64_u64(checksum, a1 as u64);

    // 2. Multi-grain coarsening & crystal solidification fronts
    grid.init_polycrystal(eps);
    let pe0 = grid.free_energy();
    for _ in 0..75 {
        grid.step();
    }
    let pe1 = grid.free_energy();
    if !(pe1 < pe0) {
        return 0xDEAD_A11E_0000_0002;
    }

    for i in 0..GRID_LEN {
        let v = grid.phi[i];
        if !v.is_finite() || v > 1.05 || v < -1.05 {
            return 0xDEAD_A11E_0000_0003;
        }
        checksum = fnv1a64_u64(checksum, v.to_bits());
    }
    checksum = fnv1a64_u64(checksum, pe1.to_bits());

    checksum
}
