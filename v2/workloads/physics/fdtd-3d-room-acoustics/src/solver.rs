use core::arch::wasm32::*;
use crate::geometry::{grid_idx, CellKind, RoomGeometry, GRID_LEN, NX, NY, NZ, SX};
use crate::impedance::MaterialBank;

pub const N_STEPS: usize = 256;

/// Courant number lambda = c * dt / dx.
/// Chosen <= 1/sqrt(3) = 0.57735 so both the 27-point IWB interior stencil and
/// locally-reacting 7-point DIF impedance boundaries are simultaneously CFL-stable.
pub const LAMBDA: f32 = 0.54;

pub struct FdtdResult {
    pub mic_rirs: [[f32; N_STEPS]; 4],
    pub final_energy: f32,
    pub peak_pressure: f32,
    pub boundary_dissipated: f32,
}

/// Bandlimited Ricker wavelet (2nd derivative of Gaussian) acoustic source injection.
/// Produces clean broadband acoustic excitation spanning low, mid, and high frequency bands.
#[inline]
fn ricker_source(step: usize) -> f32 {
    let t = (step as f32) - 14.0;
    let sigma = 4.2f32;
    let u = t / sigma;
    let u2 = u * u;
    (1.0 - 2.0 * u2) * libm_expf(-u2)
}

/// Fast accurate expf approximation for smooth Gaussian envelope (avoids any libm host call)
#[inline]
fn libm_expf(x: f32) -> f32 {
    if x < -20.0 {
        return 0.0;
    }
    // Range reduction: x = k * ln(2) + r, |r| <= ln(2)/2
    let inv_ln2 = 1.4426950408889634f32;
    let ln2 = 0.6931471805599453f32;
    let kf = (x * inv_ln2).round();
    let k = kf as i32;
    let r = x - kf * ln2;
    // Degree-5 minimax Taylor polynomial on [-0.35, 0.35]
    let p = 1.0 + r * (1.0 + r * (0.5 + r * (0.16666667 + r * (0.041666668 + r * 0.008333334))));
    let bits = ((k + 127).clamp(1, 254) as u32) << 23;
    p * f32::from_bits(bits)
}

pub fn run_fdtd_simulation(room: &mut RoomGeometry, materials: &MaterialBank) -> FdtdResult {
    // Ping-pong 3D pressure grids (16-byte aligned naturally on Wasm allocator, padded X stride SX=32)
    let mut p_prev = vec![0.0f32; GRID_LEN];
    let mut p_curr = vec![0.0f32; GRID_LEN];
    let mut p_next = vec![0.0f32; GRID_LEN];

    let lam2 = LAMBDA * LAMBDA;
    // Interpolated Wideband (IWB) 27-point compact stencil coefficients (a = 0.25, b = 0.0625)
    let d1 = lam2 * 0.25;   // 6 axial neighbors
    let d2 = lam2 * 0.125;  // 12 face-diagonal neighbors
    let d3 = lam2 * 0.0625; // 8 corner-diagonal neighbors
    let d0 = 2.0 - lam2 * 3.5;

    let vd0 = f32x4_splat(d0);
    let vd1 = f32x4_splat(d1);
    let vd2 = f32x4_splat(d2);
    let vd3 = f32x4_splat(d3);

    let src_idx = grid_idx(
        room.source_pos.x as usize,
        room.source_pos.y as usize,
        room.source_pos.z as usize,
    );
    let mic_idx = [
        grid_idx(room.mic_positions[0].x as usize, room.mic_positions[0].y as usize, room.mic_positions[0].z as usize),
        grid_idx(room.mic_positions[1].x as usize, room.mic_positions[1].y as usize, room.mic_positions[1].z as usize),
        grid_idx(room.mic_positions[2].x as usize, room.mic_positions[2].y as usize, room.mic_positions[2].z as usize),
        grid_idx(room.mic_positions[3].x as usize, room.mic_positions[3].y as usize, room.mic_positions[3].z as usize),
    ];

    let mut mic_rirs = [[0.0f32; N_STEPS]; 4];
    let mut peak_pressure: f32 = 0.0;
    let mut boundary_dissipated: f32 = 0.0;

    let stride_y = SX;
    let stride_z = SX * NY;

    for step in 0..N_STEPS {
        // 1. Vectorized 27-point IWB FDTD interior update over all 3D planes (SIMD f32x4 along X)
        //    We compute the SIMD stencil across x = 1..NX-1 in 4-wide chunks, then mask/overwrite
        //    non-interior cells via the exact boundary impedance pass and solid zeroing!
        unsafe {
            let curr_ptr = p_curr.as_ptr();
            let prev_ptr = p_prev.as_ptr();
            let next_ptr = p_next.as_mut_ptr();
            let kind_ptr = room.cell_kind.as_ptr();

            for z in 1..(NZ - 1) {
                let z_off = z * stride_z;
                for y in 1..(NY - 1) {
                    let row_off = z_off + y * stride_y;
                    let mut x = 1usize;
                    while x + 4 <= NX - 1 {
                        let base = row_off + x;
                        // Fast skip if all 4 cells are solid
                        let k0 = *kind_ptr.add(base);
                        let k1 = *kind_ptr.add(base + 1);
                        let k2 = *kind_ptr.add(base + 2);
                        let k3 = *kind_ptr.add(base + 3);
                        if (k0 | k1 | k2 | k3) == 0 {
                            x += 4;
                            continue;
                        }

                        // Load center & 6 axial neighbors
                        let c = v128_load(curr_ptr.add(base) as *const v128);
                        let prev = v128_load(prev_ptr.add(base) as *const v128);

                        let xm = v128_load(curr_ptr.add(base - 1) as *const v128);
                        let xp = v128_load(curr_ptr.add(base + 1) as *const v128);
                        let ym = v128_load(curr_ptr.add(base - stride_y) as *const v128);
                        let yp = v128_load(curr_ptr.add(base + stride_y) as *const v128);
                        let zm = v128_load(curr_ptr.add(base - stride_z) as *const v128);
                        let zp = v128_load(curr_ptr.add(base + stride_z) as *const v128);
                        let s_axial = f32x4_add(
                            f32x4_add(f32x4_add(xm, xp), f32x4_add(ym, yp)),
                            f32x4_add(zm, zp),
                        );

                        // 12 face-diagonal neighbors (xy, xz, yz planes)
                        let s_xy = f32x4_add(
                            f32x4_add(
                                v128_load(curr_ptr.add(base - stride_y - 1) as *const v128),
                                v128_load(curr_ptr.add(base - stride_y + 1) as *const v128),
                            ),
                            f32x4_add(
                                v128_load(curr_ptr.add(base + stride_y - 1) as *const v128),
                                v128_load(curr_ptr.add(base + stride_y + 1) as *const v128),
                            ),
                        );
                        let s_xz = f32x4_add(
                            f32x4_add(
                                v128_load(curr_ptr.add(base - stride_z - 1) as *const v128),
                                v128_load(curr_ptr.add(base - stride_z + 1) as *const v128),
                            ),
                            f32x4_add(
                                v128_load(curr_ptr.add(base + stride_z - 1) as *const v128),
                                v128_load(curr_ptr.add(base + stride_z + 1) as *const v128),
                            ),
                        );
                        let s_yz = f32x4_add(
                            f32x4_add(
                                v128_load(curr_ptr.add(base - stride_z - stride_y) as *const v128),
                                v128_load(curr_ptr.add(base - stride_z + stride_y) as *const v128),
                            ),
                            f32x4_add(
                                v128_load(curr_ptr.add(base + stride_z - stride_y) as *const v128),
                                v128_load(curr_ptr.add(base + stride_z + stride_y) as *const v128),
                            ),
                        );
                        let s_face = f32x4_add(f32x4_add(s_xy, s_xz), s_yz);

                        // 8 corner-diagonal neighbors
                        let s_c0 = f32x4_add(
                            f32x4_add(
                                v128_load(curr_ptr.add(base - stride_z - stride_y - 1) as *const v128),
                                v128_load(curr_ptr.add(base - stride_z - stride_y + 1) as *const v128),
                            ),
                            f32x4_add(
                                v128_load(curr_ptr.add(base - stride_z + stride_y - 1) as *const v128),
                                v128_load(curr_ptr.add(base - stride_z + stride_y + 1) as *const v128),
                            ),
                        );
                        let s_c1 = f32x4_add(
                            f32x4_add(
                                v128_load(curr_ptr.add(base + stride_z - stride_y - 1) as *const v128),
                                v128_load(curr_ptr.add(base + stride_z - stride_y + 1) as *const v128),
                            ),
                            f32x4_add(
                                v128_load(curr_ptr.add(base + stride_z + stride_y - 1) as *const v128),
                                v128_load(curr_ptr.add(base + stride_z + stride_y + 1) as *const v128),
                            ),
                        );
                        let s_corner = f32x4_add(s_c0, s_c1);

                        let res = f32x4_sub(
                            f32x4_add(
                                f32x4_add(f32x4_mul(vd0, c), f32x4_mul(vd1, s_axial)),
                                f32x4_add(f32x4_mul(vd2, s_face), f32x4_mul(vd3, s_corner)),
                            ),
                            prev,
                        );
                        v128_store(next_ptr.add(base) as *mut v128, res);

                        // Zero out any solid lane inside this 4-wide vector
                        if k0 == CellKind::Solid as u8 { *next_ptr.add(base) = 0.0; }
                        if k1 == CellKind::Solid as u8 { *next_ptr.add(base + 1) = 0.0; }
                        if k2 == CellKind::Solid as u8 { *next_ptr.add(base + 2) = 0.0; }
                        if k3 == CellKind::Solid as u8 { *next_ptr.add(base + 3) = 0.0; }

                        x += 4;
                    }
                    // Scalar tail for remaining interior X cells
                    while x < NX - 1 {
                        let base = row_off + x;
                        if *kind_ptr.add(base) == CellKind::InteriorAir as u8 {
                            let c = *curr_ptr.add(base);
                            let prev = *prev_ptr.add(base);
                            let s_axial = *curr_ptr.add(base - 1)
                                + *curr_ptr.add(base + 1)
                                + *curr_ptr.add(base - stride_y)
                                + *curr_ptr.add(base + stride_y)
                                + *curr_ptr.add(base - stride_z)
                                + *curr_ptr.add(base + stride_z);
                            let s_face = *curr_ptr.add(base - stride_y - 1)
                                + *curr_ptr.add(base - stride_y + 1)
                                + *curr_ptr.add(base + stride_y - 1)
                                + *curr_ptr.add(base + stride_y + 1)
                                + *curr_ptr.add(base - stride_z - 1)
                                + *curr_ptr.add(base - stride_z + 1)
                                + *curr_ptr.add(base + stride_z - 1)
                                + *curr_ptr.add(base + stride_z + 1)
                                + *curr_ptr.add(base - stride_z - stride_y)
                                + *curr_ptr.add(base - stride_z + stride_y)
                                + *curr_ptr.add(base + stride_z - stride_y)
                                + *curr_ptr.add(base + stride_z + stride_y);
                            let s_corner = *curr_ptr.add(base - stride_z - stride_y - 1)
                                + *curr_ptr.add(base - stride_z - stride_y + 1)
                                + *curr_ptr.add(base - stride_z + stride_y - 1)
                                + *curr_ptr.add(base - stride_z + stride_y + 1)
                                + *curr_ptr.add(base + stride_z - stride_y - 1)
                                + *curr_ptr.add(base + stride_z - stride_y + 1)
                                + *curr_ptr.add(base + stride_z + stride_y - 1)
                                + *curr_ptr.add(base + stride_z + stride_y + 1);
                            *next_ptr.add(base) = d0 * c + d1 * s_axial + d2 * s_face + d3 * s_corner - prev;
                        }
                        x += 1;
                    }
                }
            }
        }

        // 2. Frequency-dependent locally-reacting Digital Impedance Filter (DIF) boundary pass
        for bc in &mut room.boundary_cells {
            let idx = bc.idx;
            let mask = bc.air_mask;
            let mut s_air = 0.0f32;
            if (mask & 0x01) != 0 { s_air += p_curr[idx + 1]; }
            if (mask & 0x02) != 0 { s_air += p_curr[idx - 1]; }
            if (mask & 0x04) != 0 { s_air += p_curr[idx + stride_y]; }
            if (mask & 0x08) != 0 { s_air += p_curr[idx - stride_y]; }
            if (mask & 0x10) != 0 { s_air += p_curr[idx + stride_z]; }
            if (mask & 0x20) != 0 { s_air += p_curr[idx - stride_z]; }

            let k_faces = bc.solid_count as f32;
            let n_air = 6.0 - k_faces;
            let p_c = p_curr[idx];
            let p_p = p_prev[idx];

            if bc.solid_count == 0 {
                // Diagonal-adjacent diffraction edge air cell: standard 7-point leapfrog update
                p_next[idx] = lam2 * s_air + (2.0 - 6.0 * lam2) * p_c - p_p;
                continue;
            }

            let flt = materials.get(bc.mat_id);
            let kl = k_faces * LAMBDA;
            let kl_b0 = kl * flt.b0;

            let rhs = lam2 * s_air
                + (2.0 - n_air * lam2) * p_c
                - (1.0 - kl_b0) * p_p
                - 2.0 * kl * bc.s1;
            let p_new = rhs / (1.0 + kl_b0);
            p_next[idx] = p_new;

            // Update 2nd-order Direct Form II Transposed admittance filter states
            let v = 0.5 * (p_new - p_p);
            let y_adm = flt.b0 * v + bc.s1;
            bc.s1 = flt.b1 * v - flt.a1 * y_adm + bc.s2;
            bc.s2 = flt.b2 * v - flt.a2 * y_adm;

            boundary_dissipated += (v * y_adm).abs();
        }

        // 3. Soft Ricker wavelet source injection (first 48 steps)
        if step < 48 {
            p_next[src_idx] += ricker_source(step);
        }

        // 4. Record virtual microphone array impulse responses
        for m in 0..4 {
            let val = p_next[mic_idx[m]];
            mic_rirs[m][step] = val;
            let av = val.abs();
            if av > peak_pressure {
                peak_pressure = av;
            }
        }

        // 5. Ping-pong rotate grids (zero-copy pointer swaps)
        core::mem::swap(&mut p_prev, &mut p_curr);
        core::mem::swap(&mut p_curr, &mut p_next);
    }

    // Compute final 3D acoustic field energy using f32x4 SIMD
    let mut energy_vec = f32x4_splat(0.0);
    let mut i = 0usize;
    unsafe {
        let ptr = p_curr.as_ptr();
        while i + 4 <= GRID_LEN {
            let v = v128_load(ptr.add(i) as *const v128);
            energy_vec = f32x4_add(energy_vec, f32x4_mul(v, v));
            i += 4;
        }
    }
    let final_energy = f32x4_extract_lane::<0>(energy_vec)
        + f32x4_extract_lane::<1>(energy_vec)
        + f32x4_extract_lane::<2>(energy_vec)
        + f32x4_extract_lane::<3>(energy_vec);

    FdtdResult {
        mic_rirs,
        final_energy,
        peak_pressure,
        boundary_dissipated,
    }
}
