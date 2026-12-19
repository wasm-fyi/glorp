import {
  MAX_SEGS,
  SEG_AX, SEG_AY, SEG_AZ,
  SEG_BX, SEG_BY, SEG_BZ,
  SEG_LX, SEG_LY, SEG_LZ,
  SEG_CUR,
  DIPOLE_COUNT, DIPOLE_BUF
} from "./coil";

// 8x8x8 = 512 3D evaluation grid points
const GRID_N: i32 = 8;
const GRID_POINTS: i32 = 512;
const GRID_BX: usize = memory.data(2048);
const GRID_BY: usize = memory.data(2048);
const GRID_BZ: usize = memory.data(2048);
const HIST_BINS: i32 = 64;
const HIST_BUF: usize = memory.data(256);

const EPS_SQ: f32 = 1e-10;
const EPS_LEN: f32 = 1e-6;

@inline
function hsumF32x4(v: v128): f32 {
  return (
    f32x4.extract_lane(v, 0) +
    f32x4.extract_lane(v, 1) +
    f32x4.extract_lane(v, 2) +
    f32x4.extract_lane(v, 3)
  );
}

// Evaluates B = (Bx, By, Bz) at point (px, py, pz) summed over wire segments [startSeg, endSeg)
// using 4-lane f32x4 SIMD Biot-Savart kernel.
export function evalBFieldRange(
  px: f32, py: f32, pz: f32,
  startSeg: i32, endSeg: i32,
  outPtr: usize
): void {
  const vPx = f32x4.splat(px);
  const vPy = f32x4.splat(py);
  const vPz = f32x4.splat(pz);
  const vEpsSq = f32x4.splat(EPS_SQ);
  const vEpsLen = f32x4.splat(EPS_LEN);

  let accBx = f32x4.splat(0.0);
  let accBy = f32x4.splat(0.0);
  let accBz = f32x4.splat(0.0);

  for (let i: i32 = startSeg; i < endSeg; i += 4) {
    const off: usize = <usize>i << 2;

    const ax = v128.load(SEG_AX + off);
    const ay = v128.load(SEG_AY + off);
    const az = v128.load(SEG_AZ + off);
    const bx = v128.load(SEG_BX + off);
    const by = v128.load(SEG_BY + off);
    const bz = v128.load(SEG_BZ + off);
    const lx = v128.load(SEG_LX + off);
    const ly = v128.load(SEG_LY + off);
    const lz = v128.load(SEG_LZ + off);
    const cur = v128.load(SEG_CUR + off);

    // r1 = p - a, r2 = p - b
    const r1x = f32x4.sub(vPx, ax);
    const r1y = f32x4.sub(vPy, ay);
    const r1z = f32x4.sub(vPz, az);

    const r2x = f32x4.sub(vPx, bx);
    const r2y = f32x4.sub(vPy, by);
    const r2z = f32x4.sub(vPz, bz);

    // |r1| and |r2|
    const r1Len = f32x4.add(
      f32x4.sqrt(
        f32x4.add(
          f32x4.add(f32x4.mul(r1x, r1x), f32x4.mul(r1y, r1y)),
          f32x4.mul(r1z, r1z)
        )
      ),
      vEpsLen
    );
    const r2Len = f32x4.add(
      f32x4.sqrt(
        f32x4.add(
          f32x4.add(f32x4.mul(r2x, r2x), f32x4.mul(r2y, r2y)),
          f32x4.mul(r2z, r2z)
        )
      ),
      vEpsLen
    );

    // L x r1
    const cx = f32x4.sub(f32x4.mul(ly, r1z), f32x4.mul(lz, r1y));
    const cy = f32x4.sub(f32x4.mul(lz, r1x), f32x4.mul(lx, r1z));
    const cz = f32x4.sub(f32x4.mul(lx, r1y), f32x4.mul(ly, r1x));

    const cSq = f32x4.add(
      f32x4.add(f32x4.mul(cx, cx), f32x4.mul(cy, cy)),
      f32x4.add(f32x4.mul(cz, cz), vEpsSq)
    );

    // dot1 = L . r1, dot2 = L . r2
    const dot1 = f32x4.add(
      f32x4.add(f32x4.mul(lx, r1x), f32x4.mul(ly, r1y)),
      f32x4.mul(lz, r1z)
    );
    const dot2 = f32x4.add(
      f32x4.add(f32x4.mul(lx, r2x), f32x4.mul(ly, r2y)),
      f32x4.mul(lz, r2z)
    );

    // Scalar factor = cur * (dot1/|r1| - dot2/|r2|) / |L x r1|^2
    const cosDiff = f32x4.sub(f32x4.div(dot1, r1Len), f32x4.div(dot2, r2Len));
    const factor = f32x4.mul(cur, f32x4.div(cosDiff, cSq));

    accBx = f32x4.add(accBx, f32x4.mul(cx, factor));
    accBy = f32x4.add(accBy, f32x4.mul(cy, factor));
    accBz = f32x4.add(accBz, f32x4.mul(cz, factor));
  }

  store<f32>(outPtr + 0, hsumF32x4(accBx));
  store<f32>(outPtr + 4, hsumF32x4(accBy));
  store<f32>(outPtr + 8, hsumF32x4(accBz));
}

const SCRATCH_B: usize = memory.data(32);

export function solveBiotSavartField(): u64 {
  // 1. Evaluate 3D B-field across 8x8x8 interior grid [-0.075, +0.075]^3
  let gIdx: i32 = 0;
  for (let iz: i32 = 0; iz < GRID_N; iz++) {
    const pz: f32 = <f32>(-0.075) + <f32>iz * (<f32>0.15 / <f32>(GRID_N - 1));
    for (let iy: i32 = 0; iy < GRID_N; iy++) {
      const py: f32 = <f32>(-0.075) + <f32>iy * (<f32>0.15 / <f32>(GRID_N - 1));
      for (let ix: i32 = 0; ix < GRID_N; ix++) {
        const px: f32 = <f32>(-0.075) + <f32>ix * (<f32>0.15 / <f32>(GRID_N - 1));
        evalBFieldRange(px, py, pz, 0, MAX_SEGS, SCRATCH_B);
        const off: usize = <usize>gIdx << 2;
        store<f32>(GRID_BX + off, load<f32>(SCRATCH_B + 0));
        store<f32>(GRID_BY + off, load<f32>(SCRATCH_B + 4));
        store<f32>(GRID_BZ + off, load<f32>(SCRATCH_B + 8));
        gIdx++;
      }
    }
  }

  // 2. Compute Lorentz forces F = sum(I * (L x B_ext)) on steering coil C (segs 192..320)
  //    induced by Helmholtz coils A+B (segs 0..192) and dipoles (segs 320..512)
  let netFx: f32 = 0.0;
  let netFy: f32 = 0.0;
  let netFz: f32 = 0.0;
  let netTauX: f32 = 0.0;
  let netTauY: f32 = 0.0;
  let netTauZ: f32 = 0.0;

  for (let s: i32 = 192; s < 320; s++) {
    const off: usize = <usize>s << 2;
    const midX: f32 = <f32>0.5 * (load<f32>(SEG_AX + off) + load<f32>(SEG_BX + off));
    const midY: f32 = <f32>0.5 * (load<f32>(SEG_AY + off) + load<f32>(SEG_BY + off));
    const midZ: f32 = <f32>0.5 * (load<f32>(SEG_AZ + off) + load<f32>(SEG_BZ + off));

    evalBFieldRange(midX, midY, midZ, 0, 192, SCRATCH_B);
    const b1x = load<f32>(SCRATCH_B + 0);
    const b1y = load<f32>(SCRATCH_B + 4);
    const b1z = load<f32>(SCRATCH_B + 8);

    evalBFieldRange(midX, midY, midZ, 320, MAX_SEGS, SCRATCH_B);
    const bx = b1x + load<f32>(SCRATCH_B + 0);
    const by = b1y + load<f32>(SCRATCH_B + 4);
    const bz = b1z + load<f32>(SCRATCH_B + 8);

    // Recover current I = SEG_CUR / 1e-7
    const curI: f32 = load<f32>(SEG_CUR + off) * <f32>1e7;
    const lx: f32 = load<f32>(SEG_LX + off);
    const ly: f32 = load<f32>(SEG_LY + off);
    const lz: f32 = load<f32>(SEG_LZ + off);

    const fx: f32 = curI * (ly * bz - lz * by);
    const fy: f32 = curI * (lz * bx - lx * bz);
    const fz: f32 = curI * (lx * by - ly * bx);

    netFx += fx;
    netFy += fy;
    netFz += fz;
    netTauX += midY * fz - midZ * fy;
    netTauY += midZ * fx - midX * fz;
    netTauZ += midX * fy - midY * fx;
  }

  // 3. Evaluate magnetic torque (m x B) and gradient force nabla(m . B) on 16 dipole probes
  const hDiff: f32 = <f32>0.0005;
  const inv2h: f32 = <f32>1.0 / (<f32>2.0 * hDiff);
  let dipoleEnergySum: f32 = 0.0;

  for (let d: i32 = 0; d < DIPOLE_COUNT; d++) {
    const base: usize = DIPOLE_BUF + (<usize>d << 5);
    const px = load<f32>(base + 0);
    const py = load<f32>(base + 4);
    const pz = load<f32>(base + 8);
    const mx = load<f32>(base + 12);
    const my = load<f32>(base + 16);
    const mz = load<f32>(base + 20);

    evalBFieldRange(px, py, pz, 0, MAX_SEGS, SCRATCH_B);
    const bx = load<f32>(SCRATCH_B + 0);
    const by = load<f32>(SCRATCH_B + 4);
    const bz = load<f32>(SCRATCH_B + 8);

    dipoleEnergySum += -(mx * bx + my * by + mz * bz);
    netTauX += my * bz - mz * by;
    netTauY += mz * bx - mx * bz;
    netTauZ += mx * by - my * bx;

    // Central difference gradient along x, y, z
    evalBFieldRange(px + hDiff, py, pz, 0, MAX_SEGS, SCRATCH_B);
    const mpX = mx * load<f32>(SCRATCH_B + 0) + my * load<f32>(SCRATCH_B + 4) + mz * load<f32>(SCRATCH_B + 8);
    evalBFieldRange(px - hDiff, py, pz, 0, MAX_SEGS, SCRATCH_B);
    const mmX = mx * load<f32>(SCRATCH_B + 0) + my * load<f32>(SCRATCH_B + 4) + mz * load<f32>(SCRATCH_B + 8);
    netFx += (mpX - mmX) * inv2h;

    evalBFieldRange(px, py + hDiff, pz, 0, MAX_SEGS, SCRATCH_B);
    const mpY = mx * load<f32>(SCRATCH_B + 0) + my * load<f32>(SCRATCH_B + 4) + mz * load<f32>(SCRATCH_B + 8);
    evalBFieldRange(px, py - hDiff, pz, 0, MAX_SEGS, SCRATCH_B);
    const mmY = mx * load<f32>(SCRATCH_B + 0) + my * load<f32>(SCRATCH_B + 4) + mz * load<f32>(SCRATCH_B + 8);
    netFy += (mpY - mmY) * inv2h;

    evalBFieldRange(px, py, pz + hDiff, 0, MAX_SEGS, SCRATCH_B);
    const mpZ = mx * load<f32>(SCRATCH_B + 0) + my * load<f32>(SCRATCH_B + 4) + mz * load<f32>(SCRATCH_B + 8);
    evalBFieldRange(px, py, pz - hDiff, 0, MAX_SEGS, SCRATCH_B);
    const mmZ = mx * load<f32>(SCRATCH_B + 0) + my * load<f32>(SCRATCH_B + 4) + mz * load<f32>(SCRATCH_B + 8);
    netFz += (mpZ - mmZ) * inv2h;
  }

  // 4. Quantize B-field magnitude into 64-bin histogram using SIMD saturating float-to-int
  memory.fill(HIST_BUF, 0, 256);
  const vScale = f32x4.splat(<f32>250000.0);
  for (let i: i32 = 0; i < GRID_POINTS; i += 4) {
    const off: usize = <usize>i << 2;
    const bx = v128.load(GRID_BX + off);
    const by = v128.load(GRID_BY + off);
    const bz = v128.load(GRID_BZ + off);
    const bMag = f32x4.sqrt(
      f32x4.add(f32x4.add(f32x4.mul(bx, bx), f32x4.mul(by, by)), f32x4.mul(bz, bz))
    );
    const bins = i32x4.trunc_sat_f32x4_s(f32x4.mul(bMag, vScale));
    for (let k: i32 = 0; k < 4; k++) {
      let b: i32 = 0;
      if (k == 0) b = i32x4.extract_lane(bins, 0);
      else if (k == 1) b = i32x4.extract_lane(bins, 1);
      else if (k == 2) b = i32x4.extract_lane(bins, 2);
      else b = i32x4.extract_lane(bins, 3);
      if (b < 0) b = 0;
      if (b >= HIST_BINS) b = HIST_BINS - 1;
      const hOff: usize = HIST_BUF + (<usize>b << 2);
      store<u32>(hOff, load<u32>(hOff) + 1);
    }
  }

  // 5. FNV-1a 64-bit checksum
  let h: u64 = 14695981039346656037;
  const FNV_PRIME: u64 = 1099511628211;

  for (let i: i32 = 0; i < GRID_POINTS; i++) {
    const off: usize = <usize>i << 2;
    h = (h ^ <u64>load<u32>(GRID_BX + off)) * FNV_PRIME;
    h = (h ^ <u64>load<u32>(GRID_BY + off)) * FNV_PRIME;
    h = (h ^ <u64>load<u32>(GRID_BZ + off)) * FNV_PRIME;
  }
  for (let b: i32 = 0; b < HIST_BINS; b++) {
    h = (h ^ <u64>load<u32>(HIST_BUF + (<usize>b << 2))) * FNV_PRIME;
  }

  h = (h ^ <u64>reinterpret<u32>(netFx)) * FNV_PRIME;
  h = (h ^ <u64>reinterpret<u32>(netFy)) * FNV_PRIME;
  h = (h ^ <u64>reinterpret<u32>(netFz)) * FNV_PRIME;
  h = (h ^ <u64>reinterpret<u32>(netTauX)) * FNV_PRIME;
  h = (h ^ <u64>reinterpret<u32>(netTauY)) * FNV_PRIME;
  h = (h ^ <u64>reinterpret<u32>(netTauZ)) * FNV_PRIME;
  h = (h ^ <u64>reinterpret<u32>(dipoleEnergySum)) * FNV_PRIME;

  return h;
}
