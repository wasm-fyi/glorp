import "./abort";
import { NUM_BODIES } from "./spatial";
import {
  initQuadrupedModel,
  clearExternalWrenches,
  setExternalForce,
  evaluateRnea,
  Q_BUF,
  QD_BUF,
  QDD_BUF,
  TAU_BUF,
} from "./rnea";

const QUANT_BUF = memory.data(NUM_BODIES * 4);

export function benchmark(): u64 {
  initQuadrupedModel();

  const steps: i32 = 500;
  const dt: f32 = 0.001; // 1 kHz control loop
  let hash: u64 = 14695981039346656037;

  const scale = f32x4.splat(10000.0);

  for (let s: i32 = 0; s < steps; s++) {
    const t = <f32>s * dt;
    const omega: f32 = 12.56637; // 2 Hz trot gait

    for (let leg: i32 = 0; leg < 4; leg++) {
      const phase = ((leg == 0 || leg == 3) ? <f32>0.0 : <f32>3.14159265) + 0.25 * <f32>leg;
      const th = omega * t + phase;
      const st = Mathf.sin(th);
      const ct = Mathf.cos(th);

      const b = leg * 3;
      // Hip abduction
      store<f32>(Q_BUF + (<usize>b << 2), 0.12 * ct);
      store<f32>(QD_BUF + (<usize>b << 2), -0.12 * omega * st);
      store<f32>(QDD_BUF + (<usize>b << 2), -0.12 * omega * omega * ct);

      // Hip pitch
      store<f32>(Q_BUF + (<usize>(b + 1) << 2), 0.65 + 0.35 * st);
      store<f32>(QD_BUF + (<usize>(b + 1) << 2), 0.35 * omega * ct);
      store<f32>(QDD_BUF + (<usize>(b + 1) << 2), -0.35 * omega * omega * st);

      // Knee pitch
      store<f32>(Q_BUF + (<usize>(b + 2) << 2), -1.35 - 0.42 * ct);
      store<f32>(QD_BUF + (<usize>(b + 2) << 2), 0.42 * omega * st);
      store<f32>(QDD_BUF + (<usize>(b + 2) << 2), 0.42 * omega * omega * ct);
    }

    clearExternalWrenches();
    // Stance-phase ground reaction forces on diagonal leg pairs
    for (let leg: i32 = 0; leg < 4; leg++) {
      const phase = ((leg == 0 || leg == 3) ? <f32>0.0 : <f32>3.14159265) + 0.25 * <f32>leg;
      const stance = Mathf.sin(omega * t + phase);
      if (stance > 0.0) {
        const fz: f32 = 65.0 * stance;
        const fx: f32 = -8.0 * Mathf.cos(omega * t + phase);
        setExternalForce(leg * 3 + 2, fx, 0.0, fz, 0.0, <f32>(-0.12) * fx, 0.0);
      }
    }

    evaluateRnea();

    // SIMD128 saturating float-to-int quantization across all 12 joint torques
    for (let i: i32 = 0; i < NUM_BODIES; i += 4) {
      const off = <usize>i << 2;
      const vt = f32x4.mul(v128.load(TAU_BUF + off), scale);
      v128.store(QUANT_BUF + off, i32x4.trunc_sat_f32x4_s(vt));
    }

    for (let i: i32 = 0; i < NUM_BODIES; i++) {
      const qv = load<u32>(QUANT_BUF + (<usize>i << 2));
      hash ^= <u64>qv;
      hash *= 1099511628211;
    }

    // Periodically evaluate pure gravity + Coriolis bias vector C(q, qd) + g(q)
    if ((s & 31) == 31) {
      memory.fill(QDD_BUF, 0, <usize>(NUM_BODIES * 4));
      evaluateRnea();
      for (let i: i32 = 0; i < NUM_BODIES; i += 4) {
        const off = <usize>i << 2;
        const vt = f32x4.mul(v128.load(TAU_BUF + off), scale);
        v128.store(QUANT_BUF + off, i32x4.trunc_sat_f32x4_s(vt));
      }
      for (let i: i32 = 0; i < NUM_BODIES; i++) {
        const qv = load<u32>(QUANT_BUF + (<usize>i << 2));
        hash ^= <u64>qv;
        hash *= 1099511628211;
      }
    }
  }

  return hash;
}
