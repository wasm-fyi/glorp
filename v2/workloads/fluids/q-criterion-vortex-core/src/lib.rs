#![no_std]

mod eigen3;
mod field;

use core::cell::UnsafeCell;
use core::panic::PanicInfo;
use eigen3::q_and_lambda2;
use field::{FlowField, NCELLS, NX, NY, NZ};
use glam::{Mat3, Vec3};
use xxhash_rust::xxh3::xxh3_64;

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    loop {}
}

struct SyncFlow(UnsafeCell<FlowField>);
unsafe impl Sync for SyncFlow {}

static FLOW: SyncFlow = SyncFlow(UnsafeCell::new(FlowField::new()));

fn verify_kat() -> u64 {
    // Known-answer test: pure rigid-body rotation u = -omega*y, v = omega*x, w = 0
    // J = [[0, -omega, 0], [omega, 0, 0], [0, 0, 0]]
    // S = 0, Omega = J -> Q = omega^2, lambda1 = 0, lambda2 = -omega^2, lambda3 = -omega^2
    let omega = 3.5_f32;
    let j_rot = Mat3::from_cols(
        Vec3::new(0.0, omega, 0.0),
        Vec3::new(-omega, 0.0, 0.0),
        Vec3::new(0.0, 0.0, 0.0),
    );
    let (q, l2, ens) = q_and_lambda2(j_rot);
    if libm::fabsf(q - omega * omega) > 1e-4 {
        return 0xDEAD0001;
    }
    if libm::fabsf(l2 - (-omega * omega)) > 1e-4 {
        return 0xDEAD0002;
    }
    if libm::fabsf(ens - 2.0 * omega * omega) > 1e-4 {
        return 0xDEAD0003;
    }

    // Pure planar extensional strain: u = a*x, v = -a*y, w = 0 -> Q = -a^2 < 0, lambda2 = a^2 > 0
    let a = 2.0_f32;
    let j_strain = Mat3::from_cols(
        Vec3::new(a, 0.0, 0.0),
        Vec3::new(0.0, -a, 0.0),
        Vec3::new(0.0, 0.0, 0.0),
    );
    let (qs, l2s, _) = q_and_lambda2(j_strain);
    if qs >= -3.9 || l2s <= 3.9 {
        return 0xDEAD0004;
    }
    0
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let err = verify_kat();
    if err != 0 {
        return err;
    }

    let flow = unsafe { &mut *FLOW.0.get() };
    let h_step = core::f32::consts::TAU / (NX as f32);
    let inv_2h = 0.5 / h_step;

    let mut acc: u64 = 14695981039346656037;
    let configs = [(1.25_f32, 6.5_f32), (2.10_f32, 11.0_f32)];

    for &(re_scale, swirl) in &configs {
        flow.generate_wake_field(re_scale, swirl);
        unsafe {
            flow.compute_q_simd(inv_2h);
        }

        let mut vortex_cells: u32 = 0;
        let mut q_total: f32 = 0.0;
        let mut l2_min: f32 = 0.0;

        for z in 1..(NZ - 1) {
            for y in 1..(NY - 1) {
                for x in 1..(NX - 1) {
                    let idx = FlowField::idx(x, y, z);
                    let j = flow.jacobian_at(x, y, z, inv_2h);
                    let (q_exact, l2, enstrophy) = q_and_lambda2(j);

                    // Verify SIMD Q matches scalar exact Q on interior SIMD-covered columns
                    if x + 3 < NX - 1 {
                        let q_simd = flow.q_field[idx];
                        if libm::fabsf(q_simd - q_exact) > 1e-3 {
                            return 0xDEAD0010;
                        }
                    }

                    flow.l2_field[idx] = l2;
                    let cls: i8 = if q_exact > 0.25 && l2 < -0.25 {
                        vortex_cells += 1;
                        2
                    } else if q_exact > 0.25 || l2 < -0.25 {
                        1
                    } else if q_exact < -0.25 {
                        -1
                    } else {
                        0
                    };
                    flow.class_mask[idx] = cls;

                    q_total += q_exact + 0.05 * enstrophy;
                    if l2 < l2_min {
                        l2_min = l2;
                    }
                    // Exercise sign-extension i8 -> i64
                    acc = acc.wrapping_add((cls as i64) as u64).rotate_left(7);
                }
            }
        }

        if vortex_cells == 0 || l2_min >= 0.0 {
            return 0xDEAD0020;
        }

        // Hash classified vortex mask and quantized lambda-2 field via real xxHash3
        let mask_bytes = unsafe {
            core::slice::from_raw_parts(flow.class_mask.as_ptr() as *const u8, NCELLS)
        };
        let l2_bytes = unsafe {
            core::slice::from_raw_parts(flow.l2_field.as_ptr() as *const u8, NCELLS * 4)
        };
        let h_mask = xxh3_64(mask_bytes);
        let h_l2 = xxh3_64(l2_bytes);
        acc ^= h_mask ^ h_l2 ^ (vortex_cells as u64) ^ (q_total.to_bits() as u64);
    }

    acc
}
