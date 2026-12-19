import { NUM_JOINTS } from "./stribeck";

const GRAV: f64 = 9.80665;

// Link lengths and COM offsets (meters)
const L1: f64 = 0.42;
const C1: f64 = 0.21;
const L2: f64 = 0.38;
const C2: f64 = 0.19;
const L3: f64 = 0.14;
const C3: f64 = 0.07;
const D3: f64 = 0.045;
const L4: f64 = 0.12;
const C4: f64 = 0.06;
const E5: f64 = 0.085;

// Link masses (kg)
const M1: f64 = 5.4;
const M2: f64 = 3.8;
const M3: f64 = 2.1;
const M4: f64 = 1.4;
const M5_BASE: f64 = 0.9;

// Potential energy U(q) in Joules for a 6-DOF articulated arm carrying `payloadMass` kg.
export function computePotentialEnergy(qPtr: usize, payloadMass: f64): f64 {
  const q1: f64 = load<f64>(qPtr + 8);
  const q2: f64 = load<f64>(qPtr + 16);
  const q3: f64 = load<f64>(qPtr + 24);
  const q4: f64 = load<f64>(qPtr + 32);
  const q5: f64 = load<f64>(qPtr + 40);

  const th2: f64 = q1 + q2;
  const s1: f64 = Math.sin(q1);
  const s2: f64 = Math.sin(th2);
  const c2: f64 = Math.cos(th2);
  const s3: f64 = Math.sin(q3);
  const c3: f64 = Math.cos(q3);
  const s4: f64 = Math.sin(q4);
  const c4: f64 = Math.cos(q4);
  const s5: f64 = Math.sin(q5);
  const c5: f64 = Math.cos(q5);

  const z2: f64 = L1 * s1;
  const z3: f64 = z2 + L2 * s2;
  const wristDirZ: f64 = s2 * c4 + c2 * c3 * s4;
  const z5: f64 = z3 + L3 * s2 + L4 * wristDirZ;

  const zc1: f64 = C1 * s1;
  const zc2: f64 = z2 + C2 * s2;
  const zc3: f64 = z3 + C3 * s2 + D3 * c2 * s3;
  const zc4: f64 = z3 + L3 * s2 + C4 * wristDirZ;
  const zc5: f64 = z5 + E5 * (c2 * s3 * s5 + wristDirZ * c5);

  const m5: f64 = M5_BASE + payloadMass;
  return GRAV * (M1 * zc1 + M2 * zc2 + M3 * zc3 + M4 * zc4 + m5 * zc5);
}

// Exact analytical Lagrangian gravity torque vector tau_g[i] = dU/dq_i.
export function computeGravityTorques(qPtr: usize, payloadMass: f64, tauOutPtr: usize): void {
  const q1: f64 = load<f64>(qPtr + 8);
  const q2: f64 = load<f64>(qPtr + 16);
  const q3: f64 = load<f64>(qPtr + 24);
  const q4: f64 = load<f64>(qPtr + 32);
  const q5: f64 = load<f64>(qPtr + 40);

  const th2: f64 = q1 + q2;
  const s1: f64 = Math.sin(q1);
  const c1: f64 = Math.cos(q1);
  const s2: f64 = Math.sin(th2);
  const c2: f64 = Math.cos(th2);
  const s3: f64 = Math.sin(q3);
  const c3: f64 = Math.cos(q3);
  const s4: f64 = Math.sin(q4);
  const c4: f64 = Math.cos(q4);
  const s5: f64 = Math.sin(q5);
  const c5: f64 = Math.cos(q5);

  const m5: f64 = M5_BASE + payloadMass;

  // wristDirZ = s2*c4 + c2*c3*s4
  const wristDirZ: f64 = s2 * c4 + c2 * c3 * s4;
  // Derivatives of wristDirZ w.r.t. th2, q3, q4
  const dw_dth2: f64 = c2 * c4 - s2 * c3 * s4;
  const dw_dq3: f64  = -c2 * s3 * s4;
  const dw_dq4: f64  = -s2 * s4 + c2 * c3 * c4;

  // Cumulative upper-arm mass factors
  const m2345: f64 = M2 + M3 + M4 + m5;
  const m45: f64 = M4 + m5;

  // dz/d(th2) for links 2..5
  const dzc2_dth2: f64 = C2 * c2;
  const dzc3_dth2: f64 = C3 * c2 - D3 * s2 * s3;
  const dzc4_dth2: f64 = L3 * c2 + C4 * dw_dth2;
  const dzc5_dth2: f64 = L3 * c2 + L4 * dw_dth2 + E5 * (-s2 * s3 * s5 + dw_dth2 * c5);

  // dU/dq2 = dU/d(th2)
  const dU_dth2: f64 = GRAV * (
    M2 * dzc2_dth2 +
    M3 * dzc3_dth2 +
    M4 * dzc4_dth2 +
    m5 * dzc5_dth2 +
    (M3 + M4 + m5) * L2 * c2
  );

  // dU/dq1 = dU/d(th2) + g*(M1*C1 + m2345*L1)*c1
  const dU_dq1: f64 = dU_dth2 + GRAV * (M1 * C1 + m2345 * L1) * c1;

  // dU/dq3
  const dU_dq3: f64 = GRAV * (
    M3 * D3 * c2 * c3 +
    M4 * C4 * dw_dq3 +
    m5 * (L4 * dw_dq3 + E5 * (c2 * c3 * s5 + dw_dq3 * c5))
  );

  // dU/dq4
  const dU_dq4: f64 = GRAV * (
    M4 * C4 * dw_dq4 +
    m5 * (L4 * dw_dq4 + E5 * dw_dq4 * c5)
  );

  // dU/dq5
  const dU_dq5: f64 = GRAV * m5 * E5 * (c2 * s3 * c5 - wristDirZ * s5);

  // Unused s1 silence
  const _keep: f64 = s1;

  store<f64>(tauOutPtr, 0.0 * _keep); // waist yaw is orthogonal to gravity
  store<f64>(tauOutPtr + 8, dU_dq1);
  store<f64>(tauOutPtr + 16, dU_dth2);
  store<f64>(tauOutPtr + 24, dU_dq3);
  store<f64>(tauOutPtr + 32, dU_dq4);
  store<f64>(tauOutPtr + 40, dU_dq5);

  // Clamp unused warnings if any
  if (NUM_JOINTS < 0) store<f64>(tauOutPtr, 0.0);
}
