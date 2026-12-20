#![no_std]

mod diagnostics;
mod gray_scott;

use core::panic::PanicInfo;
use diagnostics::{analyze_pattern, SpectralScratch};
use gray_scott::{GrayScottGrid, RegimeConfig, GRID_LEN};
use xxhash_rust::xxh64::Xxh64;

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    loop {}
}

static mut GRID: GrayScottGrid = GrayScottGrid::new();
static mut SCRATCH: SpectralScratch = SpectralScratch::new();

#[inline]
fn hash_f64(h: &mut Xxh64, x: f64) {
    let clean = if x == 0.0 { 0.0 } else { x };
    h.update(&clean.to_le_bytes());
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let regimes: [RegimeConfig; 4] = [
        // 1. Mitosis / self-replicating spots
        RegimeConfig {
            feed_start: 0.0367,
            kill_start: 0.0649,
            feed_end: 0.0367,
            kill_end: 0.0649,
            du: 0.16,
            dv: 0.08,
            dt: 1.0,
            steps: 260,
        },
        // 2. Coral / labyrinthine Turing stripes
        RegimeConfig {
            feed_start: 0.0545,
            kill_start: 0.0620,
            feed_end: 0.0545,
            kill_end: 0.0620,
            du: 0.16,
            dv: 0.08,
            dt: 1.0,
            steps: 260,
        },
        // 3. Pulsating solitons & waves
        RegimeConfig {
            feed_start: 0.0250,
            kill_start: 0.0560,
            feed_end: 0.0250,
            kill_end: 0.0560,
            du: 0.16,
            dv: 0.08,
            dt: 1.0,
            steps: 260,
        },
        // 4. Multi-stage morphogenesis ramp (spots -> stripes)
        RegimeConfig {
            feed_start: 0.0370,
            kill_start: 0.0640,
            feed_end: 0.0520,
            kill_end: 0.0610,
            du: 0.16,
            dv: 0.08,
            dt: 1.0,
            steps: 300,
        },
    ];

    let mut hasher = Xxh64::new(0x4752415953434F54u64);

    // SAFETY: single-threaded Wasm core module; grid and scratch are fully re-seeded each call.
    unsafe {
        let gs = &mut *core::ptr::addr_of_mut!(GRID);
        let sc = &mut *core::ptr::addr_of_mut!(SCRATCH);

        for (idx, cfg) in regimes.iter().enumerate() {
            gs.seed_pattern(idx as u32);
            gs.run_regime(cfg);

            let spec = analyze_pattern(gs, sc);
            if !spec.mean_v.is_finite() || !spec.spectral_entropy.is_finite() {
                return 0xDEAD0001u64 + idx as u64;
            }

            hash_f64(&mut hasher, spec.mean_v);
            hash_f64(&mut hasher, spec.var_v);
            hash_f64(&mut hasher, spec.grad_energy);
            hasher.update(&spec.dominant_k.to_le_bytes());
            hash_f64(&mut hasher, spec.peak_power);
            hash_f64(&mut hasher, spec.spectral_entropy);

            for i in (0..GRID_LEN).step_by(16) {
                hash_f64(&mut hasher, gs.u[i]);
                hash_f64(&mut hasher, gs.v[i]);
            }
        }
    }

    hasher.digest()
}
