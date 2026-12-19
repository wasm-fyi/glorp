mod crank_nicolson;
mod kinetics;

use crank_nicolson::{idx, ReactorBed, NCELLS, NR, NZ};
use kinetics::integrate_reaction_ode;
use libm::sin;
use xxhash_rust::xxh64::Xxh64;

#[link(wasm_import_module = "cat_v3")]
extern "C" {
    fn cat_rt_reset();
    fn cat_rt_digest() -> u64;
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    unsafe { cat_rt_reset() };

    let mut bed = ReactorBed::new();
    let dt = 0.0025;

    for step in 0..38 {
        let t = (step as f64) * dt;
        // Pulsating rich/lean exhaust cycle inducing exothermic light-off & hotspot migration
        let pulse = 0.5 + 0.5 * sin(t * 24.0);
        let in_co = 0.018 + 0.012 * pulse;
        let in_hc = 0.005 + 0.004 * (1.0 - pulse);
        let in_o2 = 0.065 + 0.015 * (1.0 - pulse);
        let in_temp = 585.0 + 75.0 * pulse;

        // 1. Axial Crank-Nicolson convection-diffusion for CO, HC, O2, T
        bed.crank_nicolson_axial_sweep(0, 2.4e-4, in_co, dt);
        bed.crank_nicolson_axial_sweep(1, 1.9e-4, in_hc, dt);
        bed.crank_nicolson_axial_sweep(2, 2.6e-4, in_o2, dt);
        bed.crank_nicolson_axial_sweep(3, 6.5e-5, in_temp, dt);

        // 2. Radial Crank-Nicolson cylindrical dispersion & wall cooling
        bed.crank_nicolson_radial_sweep(0, 1.2e-4, 0.0, dt);
        bed.crank_nicolson_radial_sweep(1, 9.5e-5, 0.0, dt);
        bed.crank_nicolson_radial_sweep(2, 1.4e-4, 0.0, dt);
        bed.crank_nicolson_radial_sweep(3, 8.0e-5, 440.0, dt);

        // 3. Stiff Langmuir-Hinshelwood implicit Newton ODE reaction step per cell
        for r in 0..NR {
            for z in 0..NZ {
                let id = idx(r, z);
                let mut co = bed.c_co[id];
                let mut hc = bed.c_hc[id];
                let mut o2 = bed.c_o2[id];
                let mut temp = bed.temp[id];

                let co_before = co;
                integrate_reaction_ode(&mut co, &mut hc, &mut o2, &mut temp, dt);

                bed.c_co[id] = co;
                bed.c_hc[id] = hc;
                bed.c_o2[id] = o2;
                bed.temp[id] = temp;

                if temp > bed.peak_temp {
                    bed.peak_temp = temp;
                }
                if co_before > co {
                    bed.total_conversions += co_before - co;
                }
            }
        }
    }

    let energy = bed.relaxed_simd_energy_norm();

    let mut hasher = Xxh64::new(0x4341_5442_4544_33u64);
    for i in 0..NCELLS {
        let qt = (bed.temp[i] * 100.0) as i32;
        let qco = (bed.c_co[i] * 100000.0) as i32;
        let qhc = (bed.c_hc[i] * 100000.0) as i32;
        hasher.update(&qt.to_le_bytes());
        hasher.update(&qco.to_le_bytes());
        hasher.update(&qhc.to_le_bytes());
    }
    hasher.update(&((bed.peak_temp * 100.0) as u64).to_le_bytes());
    hasher.update(&((bed.total_conversions * 1e6) as u64).to_le_bytes());
    hasher.update(&((energy * 10.0) as u64).to_le_bytes());

    hasher.digest() ^ unsafe { cat_rt_digest() }
}
