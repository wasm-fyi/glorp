export const NUM_JOINTS: i32 = 6;

// Static Stribeck-Coulomb-Viscous parameter tables (5 f64s per joint: Fc, Fs, vs, B, veps)
const STRIBECK_PARAMS_PTR = memory.data(NUM_JOINTS * 5 * 8);

@inline
function paramOffset(joint: i32, field: i32): usize {
  return STRIBECK_PARAMS_PTR + (<usize>(joint * 5 + field) << 3);
}

export function initStribeckTable(): void {
  // Realistic harmonic-drive / planetary-gearbox joint friction parameters (N*m, rad/s)
  const fc: StaticArray<f64>   = [2.40, 4.80, 3.20, 1.35, 0.95, 0.55];
  const fs: StaticArray<f64>   = [4.10, 8.25, 5.60, 2.30, 1.65, 0.98];
  const vs: StaticArray<f64>   = [0.065, 0.055, 0.070, 0.085, 0.090, 0.110];
  const b: StaticArray<f64>    = [0.85, 1.60, 1.15, 0.42, 0.28, 0.16];
  const veps: StaticArray<f64> = [0.012, 0.010, 0.012, 0.015, 0.015, 0.018];

  for (let i: i32 = 0; i < NUM_JOINTS; i++) {
    store<f64>(paramOffset(i, 0), unchecked(fc[i]));
    store<f64>(paramOffset(i, 1), unchecked(fs[i]));
    store<f64>(paramOffset(i, 2), unchecked(vs[i]));
    store<f64>(paramOffset(i, 3), unchecked(b[i]));
    store<f64>(paramOffset(i, 4), unchecked(veps[i]));
  }
}

@inline
function fastTanh(x: f64): f64 {
  if (x > 18.0) return 1.0;
  if (x < -18.0) return -1.0;
  const e2: f64 = Math.exp(2.0 * x);
  return (e2 - 1.0) / (e2 + 1.0);
}

// Smooth Stribeck-Coulomb + viscous feedforward curve for joint velocity `vel`.
export function evalStribeckFeedforward(joint: i32, vel: f64): f64 {
  const fc: f64   = load<f64>(paramOffset(joint, 0));
  const fs: f64   = load<f64>(paramOffset(joint, 1));
  const vs: f64   = load<f64>(paramOffset(joint, 2));
  const b: f64    = load<f64>(paramOffset(joint, 3));
  const veps: f64 = load<f64>(paramOffset(joint, 4));

  const ratio: f64 = vel / vs;
  const stribeckExp: f64 = Math.exp(-(ratio * ratio));
  const envelope: f64 = fc + (fs - fc) * stribeckExp;
  return fastTanh(vel / veps) * envelope + b * vel;
}

// Physical plant friction with sharper stiction transition (1.12x static mismatch + sharper switch).
export function evalPlantFriction(joint: i32, vel: f64): f64 {
  const fc: f64   = load<f64>(paramOffset(joint, 0));
  const fs: f64   = load<f64>(paramOffset(joint, 1)) * 1.02;
  const vs: f64   = load<f64>(paramOffset(joint, 2));
  const b: f64    = load<f64>(paramOffset(joint, 3));
  const veps: f64 = load<f64>(paramOffset(joint, 4)) * 0.35;

  const ratio: f64 = vel / vs;
  const stribeckExp: f64 = Math.exp(-(ratio * ratio));
  const envelope: f64 = fc + (fs - fc) * stribeckExp;
  return fastTanh(vel / veps) * envelope + b * vel;
}
