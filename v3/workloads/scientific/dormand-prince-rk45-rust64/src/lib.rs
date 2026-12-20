#![no_std]

extern crate alloc;

mod alloc_bump;
mod integrator;
mod systems;
mod tableau;

use alloc_bump::reset_heap;
use core::panic::PanicInfo;
use integrator::integrate_dopri5;
use libm::{fabs, sqrt};
use nalgebra::{SVector, Vector4};
use systems::{
    arenstorf_jacobi, arenstorf_rhs, kepler_energy, kepler_rhs, lotka_volterra_4_rhs,
    van_der_pol_rhs, vec_norm_diff,
};
use xxhash_rust::xxh64::Xxh64;

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    reset_heap();
    let mut hasher = Xxh64::new(0x9e37_79b9_7f4a_7c15);

    // 1. Arenstorf periodic restricted 3-body orbit (classic Hairer-Wanner DOPRI5 test)
    let y_aren0 = Vector4::new(0.994, 0.0, 0.0, -2.00158510637908252240537862224);
    let t_aren = 17.0652165601579625588917206249;
    let j0 = arenstorf_jacobi(&y_aren0);
    let res_aren = integrate_dopri5(
        arenstorf_rhs,
        y_aren0,
        0.0,
        t_aren,
        1e-4,
        1e-9,
        1e-11,
        0.25,
        20000,
        &mut hasher,
    );
    let j1 = arenstorf_jacobi(&res_aren.y_end);
    if vec_norm_diff(&res_aren.y_end, &y_aren0) > 2e-5 || fabs(j1 - j0) > 1e-7 {
        return 0xDEAD_0001;
    }
    hasher.update(&res_aren.stats.accepted.to_le_bytes());
    hasher.update(&res_aren.stats.rejected.to_le_bytes());
    hasher.update(&res_aren.stats.dense_samples.to_le_bytes());

    // 2. Eccentric two-body Kepler orbit (e = 0.65), 3 full periods (T = 6*pi)
    let ecc = 0.65;
    let y_kep0 = Vector4::new(1.0 - ecc, 0.0, 0.0, sqrt((1.0 + ecc) / (1.0 - ecc)));
    let e0 = kepler_energy(&y_kep0);
    let t_kep = 6.0 * core::f64::consts::PI;
    let res_kep = integrate_dopri5(
        kepler_rhs,
        y_kep0,
        0.0,
        t_kep,
        0.05,
        1e-9,
        1e-11,
        0.2,
        20000,
        &mut hasher,
    );
    let e1 = kepler_energy(&res_kep.y_end);
    if vec_norm_diff(&res_kep.y_end, &y_kep0) > 2e-5 || fabs(e1 - e0) > 1e-7 {
        return 0xDEAD_0002;
    }
    hasher.update(&res_kep.stats.accepted.to_le_bytes());
    hasher.update(&res_kep.stats.rejected.to_le_bytes());

    // 3. 4-species competitive Lotka-Volterra food web over t in [0, 80]
    let y_lv0 = SVector::<f64, 4>::new(0.4, 0.25, 0.35, 0.18);
    let res_lv = integrate_dopri5(
        lotka_volterra_4_rhs,
        y_lv0,
        0.0,
        80.0,
        0.1,
        1e-8,
        1e-10,
        0.5,
        10000,
        &mut hasher,
    );
    for i in 0..4 {
        if res_lv.y_end[i] <= 0.0 || res_lv.y_end[i] > 2.0 {
            return 0xDEAD_0003;
        }
    }
    hasher.update(&res_lv.stats.accepted.to_le_bytes());

    // 4. Van der Pol oscillator (mu = 3.5) over t in [0, 35]
    let y_vdp0 = SVector::<f64, 2>::new(2.0, 0.0);
    let res_vdp = integrate_dopri5(
        van_der_pol_rhs,
        y_vdp0,
        0.0,
        35.0,
        0.05,
        1e-8,
        1e-10,
        0.25,
        10000,
        &mut hasher,
    );
    if res_vdp.stats.rejected == 0 || fabs(res_vdp.y_end[0]) > 2.5 {
        return 0xDEAD_0004;
    }
    hasher.update(&res_vdp.stats.accepted.to_le_bytes());
    hasher.update(&res_vdp.stats.rejected.to_le_bytes());

    hasher.digest()
}
