import { populateVelocityTensor, MODE_STEADY_GYRE, MODE_UNSTEADY_DOUBLE_GYRE } from "./field";
import { integrateRK45 } from "./rk45";
import {
  FTLE_NX,
  FTLE_NY,
  FTLE_FIELD_PTR,
  RIBBON_X_PTR,
  RIBBON_Y_PTR,
  RIBBON_ARC_PTR,
  traceTracerRibbon,
  computeFTLEField,
} from "./ftle";

function fnv1a64U64(h: u64, v: u64): u64 {
  for (let s: u32 = 0; s < 64; s += 8) {
    h ^= (v >> s) & 0xff;
    h *= 1099511628211;
  }
  return h;
}

function fnv1a64Quant(h: u64, v: f64, scale: f64): u64 {
  if (isNaN(v)) return fnv1a64U64(h, 0xBADBADBADBAD);
  const q = <i64>Math.round(v * scale);
  return fnv1a64U64(h, <u64>q);
}

@inline
function loadF64(ptr: usize, idx: i32): f64 {
  return load<f64>(ptr + (<usize>idx << 3));
}

const RK_CHECK_PTR: usize = memory.data(4 * 8);

export function benchmark(): u64 {
  let checksum: u64 = 14695981039346656037;

  // 1. Steady gyre streamlines: verify Hamiltonian streamfunction conservation
  populateVelocityTensor(MODE_STEADY_GYRE);
  const arcSteady = traceTracerRibbon(24, 0.0, 6.0, true);
  checksum = fnv1a64Quant(checksum, arcSteady, 1e6);
  for (let i: i32 = 0; i < 24; i++) {
    checksum = fnv1a64Quant(checksum, loadF64(RIBBON_X_PTR, i), 1e6);
    checksum = fnv1a64Quant(checksum, loadF64(RIBBON_Y_PTR, i), 1e6);
    checksum = fnv1a64Quant(checksum, loadF64(RIBBON_ARC_PTR, i), 1e6);
  }
  integrateRK45(0.35, 0.5, 0.0, 5.0, true, 1e-6, RK_CHECK_PTR);
  const cx = loadF64(RK_CHECK_PTR, 0);
  const cy = loadF64(RK_CHECK_PTR, 1);
  if (cx <= 0.0 || cx >= 1.05 || cy <= 0.0 || cy >= 1.0) {
    return 0xDEAD3001;
  }
  checksum = fnv1a64Quant(checksum, cx, 1e6);
  checksum = fnv1a64Quant(checksum, cy, 1e6);

  // 2. Unsteady double-gyre pathline ribbon & chaotic mixing across separatrix
  populateVelocityTensor(MODE_UNSTEADY_DOUBLE_GYRE);
  const arcUnsteady = traceTracerRibbon(32, 0.0, 7.5, false);
  checksum = fnv1a64Quant(checksum, arcUnsteady, 1e6);
  for (let i: i32 = 0; i < 32; i++) {
    checksum = fnv1a64Quant(checksum, loadF64(RIBBON_X_PTR, i), 1e6);
    checksum = fnv1a64Quant(checksum, loadF64(RIBBON_Y_PTR, i), 1e6);
    checksum = fnv1a64Quant(checksum, loadF64(RIBBON_ARC_PTR, i), 1e6);
  }

  // 3. Forward FTLE (repelling LCS ridge) and Backward FTLE (attracting LCS ridge)
  const maxFwd = computeFTLEField(0.0, 6.0);
  if (maxFwd <= 0.05) return 0xDEAD3002;
  checksum = fnv1a64Quant(checksum, maxFwd, 1e6);
  for (let i: i32 = 0; i < FTLE_NX * FTLE_NY; i++) {
    checksum = fnv1a64Quant(checksum, loadF64(FTLE_FIELD_PTR, i), 1e5);
  }

  const maxBwd = computeFTLEField(7.5, 1.5);
  if (maxBwd <= 0.05) return 0xDEAD3003;
  checksum = fnv1a64Quant(checksum, maxBwd, 1e6);
  for (let i: i32 = 0; i < FTLE_NX * FTLE_NY; i++) {
    checksum = fnv1a64Quant(checksum, loadF64(FTLE_FIELD_PTR, i), 1e5);
  }

  return checksum;
}
