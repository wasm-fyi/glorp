import {
  ABSORB_BUF,
  ANGLE_REFL_BUF,
  ANGLE_TRANS_BUF,
  FLUENCE_BUF,
  LX,
  LY,
  LZ,
  NX,
  NY,
  NZ,
  OPTICS_BUF,
  VOXEL_SIZE,
  voxelIndex,
} from "./medium";
import { Rng, sampleHenyeyGreenstein } from "./rng";

export class TransportSummary {
  totalLaunched: f64 = 0.0;
  totalAbsorbedCollision: f64 = 0.0;
  totalAbsorbedTrackLen: f64 = 0.0;
  totalReflected: f64 = 0.0;
  totalTransmitted: f64 = 0.0;
  totalLeaked: f64 = 0.0;
  totalCollisions: u64 = 0;
  totalVoxelSteps: u64 = 0;
}

@inline
function clampVoxel(v: i32, maxN: i32): i32 {
  if (v < 0) return 0;
  if (v >= maxN) return maxN - 1;
  return v;
}

// Trace `numPhotons` photon packets via 3D DDA optical-depth integration + Henyey-Greenstein scattering.
export function tracePhotons(
  numPhotons: i32,
  sourceMode: i32,
  rng: Rng,
  summary: TransportSummary
): void {
  const wThresh: f32 = 1e-4;
  const rouletteM: f32 = 10.0;
  const rouletteInv: f32 = 0.1;

  for (let p: i32 = 0; p < numPhotons; p++) {
    // Launch position & direction
    let pos: v128;
    let dir: v128;

    if (sourceMode == 0) {
      // Narrow Gaussian collimated beam entering at z = 0 face near (LX/2, LY/2)
      const rad: f32 = <f32>0.35 * Mathf.sqrt(<f32>-2.0 * Mathf.log(rng.nextOpen01()));
      const ang: f32 = <f32>6.283185307179586 * rng.nextF32();
      let sx: f32 = <f32>0.5 * LX + rad * Mathf.cos(ang);
      let sy: f32 = <f32>0.5 * LY + rad * Mathf.sin(ang);
      if (sx < <f32>0.01) sx = <f32>0.01;
      if (sx > LX - <f32>0.01) sx = LX - <f32>0.01;
      if (sy < <f32>0.01) sy = <f32>0.01;
      if (sy > LY - <f32>0.01) sy = LY - <f32>0.01;
      pos = f32x4(sx, sy, 1e-4, 0.0);
      dir = f32x4(0.0, 0.0, 1.0, 0.0);
    } else {
      // Isotropic point source embedded inside medium at (4.0, 4.0, 3.0)
      pos = f32x4(4.0, 4.0, 3.0, 0.0);
      const cz: f32 = <f32>2.0 * rng.nextF32() - <f32>1.0;
      const sz: f32 = Mathf.sqrt(Mathf.max(<f32>0.0, <f32>1.0 - cz * cz));
      const phi: f32 = <f32>6.283185307179586 * rng.nextF32();
      dir = f32x4(sz * Mathf.cos(phi), sz * Mathf.sin(phi), cz, 0.0);
    }

    let weight: f32 = 1.0;
    summary.totalLaunched += 1.0;

    let px = f32x4.extract_lane(pos, 0);
    let py = f32x4.extract_lane(pos, 1);
    let pz = f32x4.extract_lane(pos, 2);

    let ix = clampVoxel(<i32>Mathf.floor(px / VOXEL_SIZE), NX);
    let iy = clampVoxel(<i32>Mathf.floor(py / VOXEL_SIZE), NY);
    let iz = clampVoxel(<i32>Mathf.floor(pz / VOXEL_SIZE), NZ);

    // Draw initial optical depth tau ~ Exp(1)
    let tauRem: f32 = -Mathf.log(rng.nextOpen01());

    for (let hop: i32 = 0; hop < 4096; hop++) {
      let dx = f32x4.extract_lane(dir, 0);
      let dy = f32x4.extract_lane(dir, 1);
      let dz = f32x4.extract_lane(dir, 2);

      // Compute DDA step distances to next voxel walls
      const stepX: i32 = dx >= 0.0 ? 1 : -1;
      const stepY: i32 = dy >= 0.0 ? 1 : -1;
      const stepZ: i32 = dz >= 0.0 ? 1 : -1;

      const nextBx: f32 = <f32>(dx >= 0.0 ? ix + 1 : ix) * VOXEL_SIZE;
      const nextBy: f32 = <f32>(dy >= 0.0 ? iy + 1 : iy) * VOXEL_SIZE;
      const nextBz: f32 = <f32>(dz >= 0.0 ? iz + 1 : iz) * VOXEL_SIZE;

      const tx: f32 = Mathf.abs(dx) > 1e-12 ? (nextBx - px) / dx : 1e30;
      const ty: f32 = Mathf.abs(dy) > 1e-12 ? (nextBy - py) / dy : 1e30;
      const tz: f32 = Mathf.abs(dz) > 1e-12 ? (nextBz - pz) / dz : 1e30;

      let dsMax: f32 = tx;
      let hitAxis: i32 = 0;
      if (ty < dsMax) {
        dsMax = ty;
        hitAxis = 1;
      }
      if (tz < dsMax) {
        dsMax = tz;
        hitAxis = 2;
      }
      if (dsMax < 0.0) dsMax = 0.0;

      const vIdx = voxelIndex(ix, iy, iz);
      const optics = v128.load(OPTICS_BUF + <usize>(vIdx * 16));
      const muA = f32x4.extract_lane(optics, 0);
      const muS = f32x4.extract_lane(optics, 1);
      const muT = f32x4.extract_lane(optics, 2);
      const g = f32x4.extract_lane(optics, 3);

      const tauVoxel = muT * dsMax;
      summary.totalVoxelSteps += 1;

      if (tauRem > tauVoxel) {
        // Photon crosses voxel boundary without colliding
        tauRem -= tauVoxel;
        const stepVec = f32x4.splat(dsMax);
        pos = f32x4.add(pos, f32x4.mul(dir, stepVec));
        px = f32x4.extract_lane(pos, 0);
        py = f32x4.extract_lane(pos, 1);
        pz = f32x4.extract_lane(pos, 2);

        // Track-length fluence estimator
        const trackContrib = <f64>weight * <f64>dsMax;
        const fAddr = FLUENCE_BUF + <usize>(vIdx * 8);
        store<f64>(fAddr, load<f64>(fAddr) + trackContrib);
        summary.totalAbsorbedTrackLen += trackContrib * <f64>muA;

        if (hitAxis == 0) ix += stepX;
        else if (hitAxis == 1) iy += stepY;
        else iz += stepZ;

        // Check medium boundary exit
        if (iz < 0) {
          summary.totalReflected += <f64>weight;
          const cosExit = Mathf.min(0.9999, Mathf.abs(dz));
          const bin = <i32>(cosExit * 16.0);
          const bAddr = ANGLE_REFL_BUF + <usize>(bin * 8);
          store<f64>(bAddr, load<f64>(bAddr) + <f64>weight);
          break;
        }
        if (iz >= NZ) {
          summary.totalTransmitted += <f64>weight;
          const cosExit = Mathf.min(0.9999, Mathf.abs(dz));
          const bin = <i32>(cosExit * 16.0);
          const bAddr = ANGLE_TRANS_BUF + <usize>(bin * 8);
          store<f64>(bAddr, load<f64>(bAddr) + <f64>weight);
          break;
        }
        if (ix < 0 || ix >= NX || iy < 0 || iy >= NY) {
          summary.totalLeaked += <f64>weight;
          break;
        }
      } else {
        // Collision inside current voxel at distance ds = tauRem / muT
        const ds = tauRem / muT;
        pos = f32x4.add(pos, f32x4.mul(dir, f32x4.splat(ds)));
        px = f32x4.extract_lane(pos, 0);
        py = f32x4.extract_lane(pos, 1);
        pz = f32x4.extract_lane(pos, 2);

        const trackContrib = <f64>weight * <f64>ds;
        const fAddr = FLUENCE_BUF + <usize>(vIdx * 8);
        store<f64>(fAddr, load<f64>(fAddr) + trackContrib);
        summary.totalAbsorbedTrackLen += trackContrib * <f64>muA;

        // Implicit capture absorption
        const absFrac = muA / muT;
        const dw = <f64>weight * <f64>absFrac;
        const aAddr = ABSORB_BUF + <usize>(vIdx * 8);
        store<f64>(aAddr, load<f64>(aAddr) + dw);
        summary.totalAbsorbedCollision += dw;

        weight *= muS / muT;
        summary.totalCollisions += 1;

        // Russian roulette termination for low-weight packets
        if (weight < wThresh) {
          if (rng.nextF32() <= rouletteInv) {
            weight *= rouletteM;
          } else {
            break;
          }
        }

        // Anisotropic Henyey-Greenstein scatter & resample optical depth
        dir = sampleHenyeyGreenstein(dir, g, rng);
        tauRem = -Mathf.log(rng.nextOpen01());
      }
    }
  }
}
