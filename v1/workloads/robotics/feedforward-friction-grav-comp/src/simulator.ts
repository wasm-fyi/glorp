import { NUM_JOINTS, evalPlantFriction, evalStribeckFeedforward } from "./stribeck";
import { computeGravityTorques } from "./gravity";

// Static state arrays (6 f64 each = 48 bytes each)
const Q_PTR      = memory.data(NUM_JOINTS * 8);
const QD_PTR     = memory.data(NUM_JOINTS * 8);
const Q_REF_PTR  = memory.data(NUM_JOINTS * 8);
const QD_REF_PTR = memory.data(NUM_JOINTS * 8);
const TAU_G_PTR  = memory.data(NUM_JOINTS * 8);
const TAU_FF_PTR = memory.data(NUM_JOINTS * 8);
const TAU_ACT_PTR = memory.data(NUM_JOINTS * 8);

const INERTIA_DIAG: StaticArray<f64> = [1.85, 2.40, 1.45, 0.55, 0.35, 0.18];
const KP_GAINS: StaticArray<f64>     = [95.0, 140.0, 105.0, 48.0, 36.0, 22.0];
const KD_GAINS: StaticArray<f64>     = [14.0, 22.0, 16.0, 6.5, 4.8, 2.8];
const TAU_LIMITS: StaticArray<f64>   = [85.0, 145.0, 110.0, 42.0, 32.0, 18.0];

@inline
function clampTorque(joint: i32, tau: f64): f64 {
  const lim: f64 = unchecked(TAU_LIMITS[joint]);
  if (tau > lim) return lim;
  if (tau < -lim) return -lim;
  return tau;
}

export function getStateQPtr(): usize { return Q_PTR; }
export function getStateQdPtr(): usize { return QD_PTR; }
export function getTauGPtr(): usize { return TAU_G_PTR; }
export function getTauFfPtr(): usize { return TAU_FF_PTR; }

function evalReferenceTrajectory(mode: i32, t: f64): void {
  const twoPi: f64 = 6.283185307179586;
  for (let i: i32 = 0; i < NUM_JOINTS; i++) {
    const fi: f64 = <f64>i;
    let pos: f64 = 0.0;
    let vel: f64 = 0.0;

    if (mode == 0) {
      // Mode 0: Low-velocity stick-slip reversal sweep (v crosses zero slowly)
      const w: f64 = 0.85 + 0.15 * fi;
      const amp: f64 = 0.09 + 0.015 * fi;
      const base: f64 = 0.25 - 0.08 * fi;
      pos = base + amp * Math.sin(w * t);
      vel = amp * w * Math.cos(w * t);
    } else if (mode == 1) {
      // Mode 1: Horizontal heavy payload hold with small corrective oscillation
      const w: f64 = 1.6 + 0.2 * fi;
      const amp: f64 = 0.04;
      const base: f64 = (i == 1) ? 0.08 : ((i == 2) ? -0.06 : 0.15 * Math.cos(fi));
      pos = base + amp * Math.sin(w * t);
      vel = amp * w * Math.cos(w * t);
    } else {
      // Mode 2: Multi-joint agile slew with harmonic motion
      const w: f64 = twoPi * (0.45 + 0.08 * fi);
      const amp: f64 = 0.55 - 0.05 * fi;
      pos = amp * Math.sin(w * t);
      vel = amp * w * Math.cos(w * t);
    }

    store<f64>(Q_REF_PTR + (<usize>i << 3), pos);
    store<f64>(QD_REF_PTR + (<usize>i << 3), vel);
  }
}

export function runControlEpisode(
  mode: i32,
  steps: i32,
  dt: f64,
  payloadMass: f64,
  enableFeedforward: bool,
  hashState: u64
): u64 {
  // Initialize arm pose cleanly on reference at t = 0
  evalReferenceTrajectory(mode, 0.0);
  for (let i: i32 = 0; i < NUM_JOINTS; i++) {
    const off: usize = <usize>i << 3;
    store<f64>(Q_PTR + off, load<f64>(Q_REF_PTR + off));
    store<f64>(QD_PTR + off, 0.0);
  }

  let h: u64 = hashState;
  let sqErrSum: f64 = 0.0;

  for (let k: i32 = 0; k < steps; k++) {
    const t: f64 = <f64>k * dt;
    evalReferenceTrajectory(mode, t);

    // Compute exact Lagrangian gravity torques on current joint pose
    computeGravityTorques(Q_PTR, payloadMass, TAU_G_PTR);

    for (let i: i32 = 0; i < NUM_JOINTS; i++) {
      const off: usize = <usize>i << 3;
      const q: f64 = load<f64>(Q_PTR + off);
      const qd: f64 = load<f64>(QD_PTR + off);
      const qRef: f64 = load<f64>(Q_REF_PTR + off);
      const qdRef: f64 = load<f64>(QD_REF_PTR + off);

      const err: f64 = qRef - q;
      const derr: f64 = qdRef - qd;
      sqErrSum += err * err;

      // PD feedback controller
      let tauCmd: f64 = unchecked(KP_GAINS[i]) * err + unchecked(KD_GAINS[i]) * derr;

      // Stribeck velocity feedforward + Gravity compensation
      let tauFf: f64 = 0.0;
      if (enableFeedforward) {
        const tauGrav: f64 = load<f64>(TAU_G_PTR + off);
        const tauFric: f64 = evalStribeckFeedforward(i, qdRef);
        tauFf = tauGrav + tauFric;
        tauCmd += tauFf;
      }
      store<f64>(TAU_FF_PTR + off, tauFf);

      const tauMotor: f64 = clampTorque(i, tauCmd);
      store<f64>(TAU_ACT_PTR + off, tauMotor);

      // Plant dynamics: M_i(q) * qdd = tau_motor - tau_grav(q) - tau_friction(qd)
      const tauGravPlant: f64 = load<f64>(TAU_G_PTR + off);
      const tauFricPlant: f64 = evalPlantFriction(i, qd);
      const mEff: f64 = unchecked(INERTIA_DIAG[i]) + ((i == 1 || i == 2) ? 0.14 * payloadMass : 0.02 * payloadMass);

      const qdd: f64 = (tauMotor - tauGravPlant - tauFricPlant) / mEff;
      const qdNext: f64 = qd + qdd * dt;
      const qNext: f64 = q + qdNext * dt;

      store<f64>(QD_PTR + off, qdNext);
      store<f64>(Q_PTR + off, qNext);

      if ((k & 15) == 0) {
        const qQ: u32 = <u32>(<i32>(qNext * 1048576.0));
        const tQ: u32 = <u32>(<i32>(tauMotor * 65536.0));
        h ^= <u64>(qQ & 0xff); h *= 1099511628211;
        h ^= <u64>((qQ >> 8) & 0xff); h *= 1099511628211;
        h ^= <u64>(tQ & 0xff); h *= 1099511628211;
        h ^= <u64>((tQ >> 8) & 0xff); h *= 1099511628211;
      }
    }
  }

  // Store RMS error metric into unused slot 0 of TAU_ACT_PTR? Return via separate getter.
  store<f64>(TAU_ACT_PTR, Math.sqrt(sqErrSum / <f64>(steps * NUM_JOINTS)));
  return h;
}

export function getLastRmsError(): f64 {
  return load<f64>(TAU_ACT_PTR);
}
