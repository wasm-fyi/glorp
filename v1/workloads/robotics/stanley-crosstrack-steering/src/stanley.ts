import { PROJ_OUT_PTR, projectFrontAxle, wrapAngle } from "./path";

@inline
export function clampF64(x: f64, lo: f64, hi: f64): f64 {
  if (x < lo) return lo;
  if (x > hi) return hi;
  return x;
}

// Vehicle state indices in VEH_STATE_PTR: [x, y, yaw, vy, yawRate, steer]
export const VEH_STATE_PTR: usize = memory.data(6 * 8);

export function resetVehicle(x: f64, y: f64, yaw: f64): void {
  store<f64>(VEH_STATE_PTR + 0, x);
  store<f64>(VEH_STATE_PTR + 8, y);
  store<f64>(VEH_STATE_PTR + 16, yaw);
  store<f64>(VEH_STATE_PTR + 24, 0.0);
  store<f64>(VEH_STATE_PTR + 32, 0.0);
  store<f64>(VEH_STATE_PTR + 40, 0.0);
}

/**
 * Computes Thrun's Stanley front-axle steering law:
 *   delta = psi + atan2(k * e_ct, v + k_soft) + k_yaw * (r_des - yaw_rate) + k_steer * (delta_prev - delta)
 * where e_ct > 0 when the front axle is to the right of the path tangent (requiring positive/left steering).
 */
export function stanleySteer(
  thetaP: f64,
  yaw: f64,
  cte: f64,
  v: f64,
  kappa: f64,
  yawRate: f64,
  prevSteer: f64,
  kGain: f64,
  kSoft: f64,
  kYawDamp: f64,
  kSteerDamp: f64,
  maxSteer: f64
): f64 {
  const psi = wrapAngle(thetaP - yaw);
  const cteTerm = Math.atan2(kGain * cte, Math.abs(v) + kSoft);
  const rDes = v * kappa;
  const yawDampTerm = kYawDamp * (rDes - yawRate);
  const raw = psi + cteTerm + yawDampTerm;
  const damped = raw + kSteerDamp * (prevSteer - raw);
  return clampF64(damped, -maxSteer, maxSteer);
}

/**
 * Advances a linear-tire dynamic bicycle model + front-axle Stanley steering controller.
 * Returns [nearestIdx, cte, steer] via PROJ_OUT_PTR and VEH_STATE_PTR.
 */
export function stepStanleyVehicle(
  hintIdx: i32,
  vx: f64,
  dt: f64,
  kGain: f64,
  kSoft: f64
): i32 {
  const lf: f64 = 1.25;     // CG to front axle (m)
  const lr: f64 = 1.45;     // CG to rear axle (m)
  const mass: f64 = 1480.0; // kg
  const iz: f64 = 2450.0;   // yaw inertia (kg*m^2)
  const cf: f64 = 68000.0;  // front cornering stiffness (N/rad)
  const cr: f64 = 74000.0;  // rear cornering stiffness (N/rad)
  const maxSteer: f64 = 0.58;

  let x = load<f64>(VEH_STATE_PTR + 0);
  let y = load<f64>(VEH_STATE_PTR + 8);
  let yaw = load<f64>(VEH_STATE_PTR + 16);
  let vy = load<f64>(VEH_STATE_PTR + 24);
  let r = load<f64>(VEH_STATE_PTR + 32);
  let steer = load<f64>(VEH_STATE_PTR + 40);

  // Project front axle onto reference path
  const xf = x + lf * Math.cos(yaw);
  const yf = y + lf * Math.sin(yaw);
  const nearest = projectFrontAxle(xf, yf, hintIdx);

  const cte = load<f64>(PROJ_OUT_PTR + 8);
  const thetaP = load<f64>(PROJ_OUT_PTR + 16);
  const kappa = load<f64>(PROJ_OUT_PTR + 24);

  const steerCmd = stanleySteer(
    thetaP, yaw, cte, vx, kappa, r, steer,
    kGain, kSoft, 0.045, 0.18, maxSteer
  );

  // 1st-order steering actuator dynamics
  steer += clampF64(14.0 * (steerCmd - steer) * dt, -0.06, 0.06);

  // Dynamic bicycle tire slip integration (2 substeps for stiff tire forces at high speed)
  const subDt = 0.5 * dt;
  const vSafe = vx > 1.0 ? vx : 1.0;
  for (let s: i32 = 0; s < 2; s++) {
    const alphaF = steer - Math.atan2(vy + lf * r, vSafe);
    const alphaR = -Math.atan2(vy - lr * r, vSafe);
    const fyF = cf * alphaF;
    const fyR = cr * alphaR;

    const vyDot = (fyF + fyR) / mass - vSafe * r;
    const rDot = (lf * fyF - lr * fyR) / iz;

    vy += vyDot * subDt;
    r += rDot * subDt;

    const cy = Math.cos(yaw);
    const sy = Math.sin(yaw);
    x += (vSafe * cy - vy * sy) * subDt;
    y += (vSafe * sy + vy * cy) * subDt;
    yaw = wrapAngle(yaw + r * subDt);
  }

  store<f64>(VEH_STATE_PTR + 0, x);
  store<f64>(VEH_STATE_PTR + 8, y);
  store<f64>(VEH_STATE_PTR + 16, yaw);
  store<f64>(VEH_STATE_PTR + 24, vy);
  store<f64>(VEH_STATE_PTR + 32, r);
  store<f64>(VEH_STATE_PTR + 40, steer);
  return nearest;
}
