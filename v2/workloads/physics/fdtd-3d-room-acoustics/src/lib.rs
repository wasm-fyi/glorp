mod analysis;
mod geometry;
mod impedance;
mod solver;

use analysis::analyze_impulse_responses;
use geometry::RoomGeometry;
use impedance::MaterialBank;
use solver::{run_fdtd_simulation, N_STEPS};

const FNV_OFFSET: u64 = 14695981039346656037;
const FNV_PRIME: u64 = 1099511628211;

#[inline]
fn hash_u64(mut h: u64, v: u64) -> u64 {
    h ^= v;
    h.wrapping_mul(FNV_PRIME)
}

#[inline]
fn hash_f32(h: u64, v: f32) -> u64 {
    if !v.is_finite() {
        return hash_u64(h, 0xdeadbeef_u64);
    }
    let q = (v.clamp(-1e6, 1e6) * 1e4).trunc() as i64;
    hash_u64(h, q as u64)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut room = RoomGeometry::build();
    let materials = MaterialBank::acoustic_room_materials();
    let sim = run_fdtd_simulation(&mut room, &materials);
    let metrics = analyze_impulse_responses(&sim.mic_rirs);

    // Physical passivity & non-triviality invariants:
    // Simulation must stay finite, passive (bounded energy), and reach shadow mic via diffraction!
    assert!(sim.final_energy.is_finite() && sim.final_energy > 0.0 && sim.final_energy < 1e4);
    assert!(sim.peak_pressure.is_finite() && sim.peak_pressure > 1e-4 && sim.peak_pressure < 1e2);
    assert!(metrics.diffraction_shadow_ratio.is_finite() && metrics.diffraction_shadow_ratio > 0.1);

    let mut h = FNV_OFFSET;
    h = hash_u64(h, room.boundary_cells.len() as u64);
    h = hash_f32(h, sim.final_energy);
    h = hash_f32(h, sim.peak_pressure);
    h = hash_f32(h, sim.boundary_dissipated);
    h = hash_f32(h, metrics.diffraction_shadow_ratio);

    for m in 0..4 {
        h = hash_f32(h, room.mic_distances[m]);
        h = hash_f32(h, metrics.low_band_energy[m]);
        h = hash_f32(h, metrics.mid_band_energy[m]);
        h = hash_f32(h, metrics.high_band_energy[m]);
        h = hash_f32(h, metrics.clarity_ratio[m]);
        h = hash_f32(h, metrics.schroeder_mid_decay[m]);
        // Fold decimated impulse response waveform samples
        for s in (0..N_STEPS).step_by(8) {
            h = hash_f32(h, sim.mic_rirs[m][s]);
        }
    }

    h
}
