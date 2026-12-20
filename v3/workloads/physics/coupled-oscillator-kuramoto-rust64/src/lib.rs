#![no_std]

mod network;
mod solver;

use core::cell::UnsafeCell;
use core::panic::PanicInfo;
use network::{KuramotoNetwork, N_OSC};
use solver::{order_parameter, step_rk4, SolverScratch};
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

struct StateCell<T>(UnsafeCell<T>);
unsafe impl<T> Sync for StateCell<T> {}

struct KuramotoWorkspace {
    net: KuramotoNetwork,
    scratch: SolverScratch,
}

static WORKSPACE: StateCell<KuramotoWorkspace> = StateCell(UnsafeCell::new(KuramotoWorkspace {
    net: KuramotoNetwork::new(),
    scratch: SolverScratch::new(),
}));

#[inline]
fn quantize_f64(v: f64, scale: f64) -> [u8; 8] {
    let clamped = if v > 1000.0 {
        1000.0
    } else if v < -1000.0 {
        -1000.0
    } else {
        v
    };
    let q = libm::round(clamped * scale) as i64;
    q.to_le_bytes()
}

// Analytical 2-oscillator synchronization check:
// d(delta)/dt = (w1 - w2) - K * sin(delta) -> steady state sin(delta*) = (w1 - w2) / K
fn verify_two_oscillator_sync() -> bool {
    let w_diff = 0.50;
    let k_pair = 1.0;
    let mut delta = 0.0;
    let dt = 0.05;
    let mut s = 0;
    while s < 400 {
        let f = |d: f64| w_diff - k_pair * libm::sin(d);
        let k1 = f(delta);
        let k2 = f(delta + 0.5 * dt * k1);
        let k3 = f(delta + 0.5 * dt * k2);
        let k4 = f(delta + dt * k3);
        delta += (dt / 6.0) * (k1 + 2.0 * k2 + 2.0 * k3 + k4);
        s += 1;
    }
    let expected = libm::asin(w_diff / k_pair); // pi / 6
    libm::fabs(delta - expected) < 1e-6
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    if !verify_two_oscillator_sync() {
        return 0xDEAD_0007_0000_0001;
    }

    let ws = unsafe { &mut *WORKSPACE.0.get() };
    ws.net.build_small_world(0x9E37_79B9_7F4A_7C15);

    let couplings = [0.20_f64, 1.50_f64, 4.80_f64];
    let mut final_r = [0.0_f64; 3];
    let mut hasher = Xxh64::new(0x517C_C1B7_2722_0A95);

    let dt = 0.04;
    let mut c_idx = 0;
    while c_idx < 3 {
        let k = couplings[c_idx];
        ws.net.reset_phases(0x1234_5678_9ABC_DEF0);

        let mut step = 0;
        while step < 220 {
            step_rk4(&mut ws.net, &mut ws.scratch, k, dt);
            if (step & 15) == 15 {
                let (r, psi) = order_parameter(&ws.net.theta);
                hasher.update(&quantize_f64(r, 1_000_000.0));
                hasher.update(&quantize_f64(psi, 100_000.0));
            }
            step += 1;
        }

        let (r_end, psi_end) = order_parameter(&ws.net.theta);
        final_r[c_idx] = r_end;
        hasher.update(&quantize_f64(r_end, 1_000_000.0));
        hasher.update(&quantize_f64(psi_end, 100_000.0));

        let mut i = 0;
        while i < N_OSC {
            hasher.update(&quantize_f64(ws.net.theta[i], 100_000.0));
            i += 1;
        }
        c_idx += 1;
    }

    // Verify Kuramoto synchronization transition: strong coupling must synchronize significantly above weak coupling
    if !(final_r[2] > final_r[0] + 0.30 && final_r[2] <= 1.0001) {
        return 0xDEAD_0007_0000_0002;
    }

    hasher.digest()
}
