// 3D voxel participating medium (32 x 32 x 32) with SIMD128 f32x4 packed optical parameters
// and track-length fluence + collision absorption + angular boundary estimators.

export const NX: i32 = 32;
export const NY: i32 = 32;
export const NZ: i32 = 32;
export const NUM_VOXELS: i32 = NX * NY * NZ; // 32,768 voxels

// Physical voxel dimensions (cm)
export const VOXEL_SIZE: f32 = 0.25;
export const LX: f32 = <f32>NX * VOXEL_SIZE; // 8.0 cm
export const LY: f32 = <f32>NY * VOXEL_SIZE; // 8.0 cm
export const LZ: f32 = <f32>NZ * VOXEL_SIZE; // 8.0 cm

// Per-voxel packed [mu_a, mu_s, mu_t, g] as 16-byte aligned v128
export const OPTICS_BUF: usize = memory.data(NUM_VOXELS * 16);
// Track-length fluence estimator per voxel (f64 for high accumulation accuracy)
export const FLUENCE_BUF: usize = memory.data(NUM_VOXELS * 8);
// Collision absorption estimator per voxel (f64)
export const ABSORB_BUF: usize = memory.data(NUM_VOXELS * 8);
// Angular exit radiance histogram: 16 cosine bins for reflectance (z<=0) and transmittance (z>=LZ)
export const ANGLE_REFL_BUF: usize = memory.data(16 * 8);
export const ANGLE_TRANS_BUF: usize = memory.data(16 * 8);

@inline
export function voxelIndex(ix: i32, iy: i32, iz: i32): i32 {
  return (iz * NY + iy) * NX + ix;
}

export function clearDetectors(): void {
  memory.fill(FLUENCE_BUF, 0, <usize>(NUM_VOXELS * 8));
  memory.fill(ABSORB_BUF, 0, <usize>(NUM_VOXELS * 8));
  memory.fill(ANGLE_REFL_BUF, 0, 16 * 8);
  memory.fill(ANGLE_TRANS_BUF, 0, 16 * 8);
}

// Scenario 0: Layered turbid biological/cloud slab with dense absorbing inclusion & high-g forward scattering
// Scenario 1: Heterogeneous Gaussian plume atmosphere with isotropic + back-scattering pockets
export function buildMedium(scenario: i32): void {
  clearDetectors();

  for (let iz: i32 = 0; iz < NZ; iz++) {
    const z = (<f32>iz + 0.5) * VOXEL_SIZE;
    for (let iy: i32 = 0; iy < NY; iy++) {
      const y = (<f32>iy + 0.5) * VOXEL_SIZE;
      for (let ix: i32 = 0; ix < NX; ix++) {
        const x = (<f32>ix + 0.5) * VOXEL_SIZE;
        let muA: f32;
        let muS: f32;
        let g: f32;

        if (scenario == 0) {
          // Layered slab
          if (z < 1.5) {
            muA = 0.04;
            muS = 1.6;
            g = 0.82;
          } else if (z < 4.5) {
            muA = 0.08;
            muS = 2.8;
            g = 0.88;
          } else {
            muA = 0.05;
            muS = 1.9;
            g = 0.78;
          }

          // Dense absorbing spherical inclusion at (4.2, 4.0, 3.2)
          const dx = x - 4.2;
          const dy = y - 4.0;
          const dz = z - 3.2;
          const r2 = dx * dx + dy * dy + dz * dz;
          if (r2 < 1.44) {
            muA += 0.45 * Mathf.exp(-1.5 * r2);
            muS += 2.2 * Mathf.exp(-1.2 * r2);
          }
        } else {
          // Heterogeneous 3D Gaussian atmospheric plume + low-albedo dust core
          const dx1 = x - 3.6;
          const dy1 = y - 4.1;
          const dz1 = z - 3.8;
          const plume1 = Mathf.exp(-0.35 * (dx1 * dx1 + dy1 * dy1 + 0.6 * dz1 * dz1));

          const dx2 = x - 5.1;
          const dy2 = y - 3.3;
          const dz2 = z - 5.2;
          const plume2 = Mathf.exp(-0.55 * (dx2 * dx2 + dy2 * dy2 + dz2 * dz2));

          muA = 0.03 + 0.28 * plume2;
          muS = 0.65 + 3.4 * plume1 + 1.2 * plume2;
          g = 0.75 * plume1 - 0.28 * plume2 + 0.15;
          if (g > 0.94) g = 0.94;
          if (g < -0.75) g = -0.75;
        }

        const muT = muA + muS;
        const idx = voxelIndex(ix, iy, iz);
        v128.store(OPTICS_BUF + <usize>(idx * 16), f32x4(muA, muS, muT, g));
      }
    }
  }
}
