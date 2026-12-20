#![no_std]

extern crate alloc;

mod airfoil;
mod alloc_bump;
mod panel;

use alloc::vec::Vec;
use core::panic::PanicInfo;
use libm::{fabs, round};
use xxhash_rust::xxh3::xxh3_64;

use crate::airfoil::MultiElementAirfoil;
use crate::alloc_bump::reset_heap;
use crate::panel::{solve_hess_smith, AeroSolution};

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

fn push_quant(buf: &mut Vec<u8>, v: f64, scale: f64) {
    if v.is_nan() || !v.is_finite() {
        buf.extend_from_slice(&0xBADBADBADBADu64.to_le_bytes());
        return;
    }
    let q = round(v * scale) as i64;
    buf.extend_from_slice(&q.to_le_bytes());
}

fn serialize_solution(buf: &mut Vec<u8>, sol: &AeroSolution) {
    push_quant(buf, sol.cl_pressure, 1e6);
    push_quant(buf, sol.cl_kutta, 1e6);
    push_quant(buf, sol.cm_quarter, 1e6);
    push_quant(buf, sol.cd_pressure, 1e6);
    for &g in &sol.gammas {
        push_quant(buf, g, 1e6);
    }
    for &c in &sol.cp {
        push_quant(buf, c, 1e5);
    }
    for &vt in &sol.vt {
        push_quant(buf, vt, 1e5);
    }
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    reset_heap();

    let mut out = Vec::with_capacity(4096);

    // 1. Symmetric NACA 0012 verification (zero lift at alpha=0, theoretical lift at alpha=6 deg)
    let mut naca0012 = MultiElementAirfoil::new(1.0);
    naca0012.add_naca4(0.0, 0.4, 0.12, 1.0, 0.0, 0.0, 0.0, 28);

    let sol0 = match solve_hess_smith(&naca0012, 0.0, 1.0) {
        Some(s) => s,
        None => return 0xDEAD7001,
    };
    if fabs(sol0.cl_pressure) > 1e-6 || fabs(sol0.cl_kutta) > 1e-6 {
        return 0xDEAD7002;
    }
    serialize_solution(&mut out, &sol0);

    let sol6 = match solve_hess_smith(&naca0012, 6.0, 1.0) {
        Some(s) => s,
        None => return 0xDEAD7003,
    };
    // Verify Kutta-Joukowski agrees closely with surface pressure integration
    if sol6.cl_pressure < 0.60 || sol6.cl_pressure > 0.78 || fabs(sol6.cl_pressure - sol6.cl_kutta) > 0.06 {
        return 0xDEAD7004;
    }
    serialize_solution(&mut out, &sol6);

    // 2. Cambered NACA 2412 alpha polar sweep
    let mut naca2412 = MultiElementAirfoil::new(1.0);
    naca2412.add_naca4(0.02, 0.4, 0.12, 1.0, 0.0, 0.0, 0.0, 26);
    let alphas = [-2.0, 0.0, 4.0, 8.0, 12.0];
    let mut prev_cl = -10.0;
    for &a in &alphas {
        let sol = match solve_hess_smith(&naca2412, a, 1.0) {
            Some(s) => s,
            None => return 0xDEAD7005,
        };
        if sol.cl_pressure <= prev_cl {
            return 0xDEAD7006;
        }
        prev_cl = sol.cl_pressure;
        serialize_solution(&mut out, &sol);
    }

    // 3. Multi-element airfoil: NACA 2412 main element + NACA 4412 slotted trailing-edge flap (22 deg)
    let mut multi = MultiElementAirfoil::new(1.0);
    multi.add_naca4(0.02, 0.4, 0.12, 0.85, 0.0, 0.0, 0.0, 24);
    multi.add_naca4(0.04, 0.4, 0.12, 0.32, 0.88, -0.04, 22.0, 18);
    let sol_multi = match solve_hess_smith(&multi, 4.0, 1.0) {
        Some(s) => s,
        None => return 0xDEAD7007,
    };
    if sol_multi.cl_pressure < 1.1 || fabs(sol_multi.cl_pressure - sol_multi.cl_kutta) > 0.15 {
        return 0xDEAD7008;
    }
    serialize_solution(&mut out, &sol_multi);

    xxh3_64(&out)
}
