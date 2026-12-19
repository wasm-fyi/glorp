// Multi-axis synchronized trapezoidal velocity profile generator & 7-phase schedule.
// Uses static linear-memory buffers (--runtime stub) for zero-allocation, idempotent Wasm execution.

export const MAX_AXES: i32 = 6;
export const NUM_PHASES: i32 = 7;

// Per-axis profile layout: 16 f64 values = 128 bytes
const AXIS_F64S: i32 = 16;
const OFF_Q0: usize = 0 * 8;
const OFF_Q1: usize = 1 * 8;
const OFF_V0: usize = 2 * 8;
const OFF_V1: usize = 3 * 8;
const OFF_VMAX: usize = 4 * 8;
const OFF_AMAX: usize = 5 * 8;
const OFF_T_ACC: usize = 6 * 8;
const OFF_T_CRUISE: usize = 7 * 8;
const OFF_T_DEC: usize = 8 * 8;
const OFF_T_TOTAL: usize = 9 * 8;
const OFF_V_CRUISE: usize = 10 * 8;
const OFF_A_ACC: usize = 11 * 8;
const OFF_A_DEC: usize = 12 * 8;
const OFF_DIR: usize = 13 * 8;

// Static buffers for up to MAX_AXES axes and 7-phase segment timestamps (8 boundary timestamps + per-phase axis profiles)
const AXIS_BUF_PTR: usize = memory.data(MAX_AXES * AXIS_F64S * 8);
// 7 phases * 6 axes * 16 f64s
const PHASE_AXIS_PTR: usize = memory.data(NUM_PHASES * MAX_AXES * AXIS_F64S * 8);
// 8 boundary timestamps for 7 phases: t0..t7
const PHASE_TS_PTR: usize = memory.data((NUM_PHASES + 1) * 8);
// Temporary evaluation buffer: [pos, vel, acc]
export const EVAL_PTR: usize = memory.data(3 * 8);

@inline
function axisBase(axis: i32): usize {
  return AXIS_BUF_PTR + (<usize>axis * <usize>(AXIS_F64S * 8));
}

@inline
function phaseAxisBase(phase: i32, axis: i32): usize {
  return PHASE_AXIS_PTR + ((<usize>phase * <usize>MAX_AXES + <usize>axis) * <usize>(AXIS_F64S * 8));
}

export function getPhaseTimestamp(idx: i32): f64 {
  return load<f64>(PHASE_TS_PTR + (<usize>idx << 3));
}

@inline
function f64Abs(x: f64): f64 {
  return x < 0.0 ? -x : x;
}

@inline
function f64Max(a: f64, b: f64): f64 {
  return a > b ? a : b;
}

@inline
function f64Min(a: f64, b: f64): f64 {
  return a < b ? a : b;
}

// Plans a time-optimal trapezoidal or triangular profile for a single axis into memory at `base`.
// Supports general boundary velocities v0, v1 with |v0|, |v1| <= vmax (when dir aligns or rest-to-rest).
function planAxisMinTimeAt(base: usize, q0: f64, q1: f64, v0: f64, v1: f64, vmax: f64, amax: f64): f64 {
  const dq: f64 = q1 - q0;
  let dir: f64 = 1.0;
  if (dq < 0.0) dir = -1.0;
  else if (dq == 0.0 && (v0 + v1) < 0.0) dir = -1.0;

  const dist: f64 = f64Abs(dq);
  let v0d: f64 = dir * v0;
  let v1d: f64 = dir * v1;
  if (v0d < 0.0) v0d = 0.0;
  if (v1d < 0.0) v1d = 0.0;
  if (v0d > vmax) v0d = vmax;
  if (v1d > vmax) v1d = vmax;

  store<f64>(base + OFF_Q0, q0);
  store<f64>(base + OFF_Q1, q1);
  store<f64>(base + OFF_V0, v0);
  store<f64>(base + OFF_V1, v1);
  store<f64>(base + OFF_VMAX, vmax);
  store<f64>(base + OFF_AMAX, amax);
  store<f64>(base + OFF_DIR, dir);

  if (dist < 1e-12 && f64Abs(v0d - v1d) < 1e-12) {
    store<f64>(base + OFF_T_ACC, 0.0);
    store<f64>(base + OFF_T_CRUISE, 0.0);
    store<f64>(base + OFF_T_DEC, 0.0);
    store<f64>(base + OFF_T_TOTAL, 0.0);
    store<f64>(base + OFF_V_CRUISE, dir * v0d);
    store<f64>(base + OFF_A_ACC, 0.0);
    store<f64>(base + OFF_A_DEC, 0.0);
    return 0.0;
  }

  // Distance required to accelerate from v0d to vmax and decelerate to v1d
  const tAccFull: f64 = (vmax - v0d) / amax;
  const tDecFull: f64 = (vmax - v1d) / amax;
  const dAccFull: f64 = 0.5 * (vmax + v0d) * tAccFull;
  const dDecFull: f64 = 0.5 * (vmax + v1d) * tDecFull;

  let tAcc: f64 = 0.0;
  let tCruise: f64 = 0.0;
  let tDec: f64 = 0.0;
  let vPeak: f64 = vmax;
  let aAcc: f64 = dir * amax;
  let aDec: f64 = -dir * amax;

  if (dist >= dAccFull + dDecFull) {
    // Full trapezoidal profile reaches vmax
    tAcc = tAccFull;
    tDec = tDecFull;
    tCruise = (dist - dAccFull - dDecFull) / vmax;
    vPeak = vmax;
  } else {
    // Triangular (or ramp) profile: solve v_peak^2 = amax * dist + 0.5 * (v0d^2 + v1d^2)
    const vSq: f64 = amax * dist + 0.5 * (v0d * v0d + v1d * v1d);
    const vTri: f64 = Math.sqrt(f64Max(0.0, vSq));
    const vMinAllowed: f64 = f64Max(v0d, v1d);
    if (vTri >= vMinAllowed) {
      vPeak = vTri;
      tAcc = (vPeak - v0d) / amax;
      tDec = (vPeak - v1d) / amax;
      tCruise = 0.0;
    } else {
      // Single-ramp transition when initial or final speed dominates
      const dv: f64 = f64Abs(v1d - v0d);
      const tMinRamp: f64 = dv / amax;
      const dMinRamp: f64 = 0.5 * (v0d + v1d) * tMinRamp;
      if (dist >= dMinRamp) {
        // Coast at lower/higher boundary velocity and ramp
        const tTotalMin: f64 = tMinRamp + (dist - dMinRamp) / f64Max(1e-9, f64Min(v0d, v1d));
        if (v1d >= v0d) {
          tAcc = tMinRamp;
          tCruise = tTotalMin - tMinRamp;
          tDec = 0.0;
          vPeak = v1d;
        } else {
          tAcc = 0.0;
          tCruise = tTotalMin - tMinRamp;
          tDec = tMinRamp;
          vPeak = v0d;
        }
      } else {
        // Scale acceleration to hit exact distance & velocity change
        const aReq: f64 = (v1d * v1d - v0d * v0d) / (2.0 * f64Max(1e-12, dist));
        const tReq: f64 = (2.0 * dist) / f64Max(1e-9, v0d + v1d);
        tAcc = tReq;
        tCruise = 0.0;
        tDec = 0.0;
        vPeak = v1d;
        aAcc = dir * aReq;
        aDec = 0.0;
      }
    }
  }

  const tTotal: f64 = tAcc + tCruise + tDec;
  store<f64>(base + OFF_T_ACC, tAcc);
  store<f64>(base + OFF_T_CRUISE, tCruise);
  store<f64>(base + OFF_T_DEC, tDec);
  store<f64>(base + OFF_T_TOTAL, tTotal);
  store<f64>(base + OFF_V_CRUISE, dir * vPeak);
  store<f64>(base + OFF_A_ACC, aAcc);
  store<f64>(base + OFF_A_DEC, aDec);
  return tTotal;
}

// Re-times a planned axis profile at `base` to hit exact synchronized duration `tSync >= tTotal`.
function rescaleAxisToDurationAt(base: usize, tSync: f64): void {
  const q0: f64 = load<f64>(base + OFF_Q0);
  const q1: f64 = load<f64>(base + OFF_Q1);
  const v0: f64 = load<f64>(base + OFF_V0);
  const v1: f64 = load<f64>(base + OFF_V1);
  const vmax: f64 = load<f64>(base + OFF_VMAX);
  const amax: f64 = load<f64>(base + OFF_AMAX);
  const dir: f64 = load<f64>(base + OFF_DIR);
  const tOrig: f64 = load<f64>(base + OFF_T_TOTAL);

  if (tSync <= tOrig + 1e-12 || tSync <= 1e-12) return;

  const dist: f64 = f64Abs(q1 - q0);
  if (dist < 1e-12 && f64Abs(v0) < 1e-12 && f64Abs(v1) < 1e-12) {
    store<f64>(base + OFF_T_ACC, 0.0);
    store<f64>(base + OFF_T_CRUISE, tSync);
    store<f64>(base + OFF_T_DEC, 0.0);
    store<f64>(base + OFF_T_TOTAL, tSync);
    store<f64>(base + OFF_V_CRUISE, 0.0);
    store<f64>(base + OFF_A_ACC, 0.0);
    store<f64>(base + OFF_A_DEC, 0.0);
    return;
  }

  let v0d: f64 = f64Max(0.0, dir * v0);
  let v1d: f64 = f64Max(0.0, dir * v1);
  if (v0d > vmax) v0d = vmax;
  if (v1d > vmax) v1d = vmax;

  // Solve quadratic for cruise velocity v_c with fixed acceleration amax:
  // v_c^2 - (v0d + v1d + amax * tSync)*v_c + amax * dist + 0.5*(v0d^2 + v1d^2) = 0
  const b: f64 = v0d + v1d + amax * tSync;
  const c: f64 = amax * dist + 0.5 * (v0d * v0d + v1d * v1d);
  const disc: f64 = b * b - 4.0 * c;

  if (disc >= 0.0) {
    const vc: f64 = 0.5 * (b - Math.sqrt(disc));
    const tAcc: f64 = (vc - v0d) / amax;
    const tDec: f64 = (vc - v1d) / amax;
    const tCruise: f64 = tSync - tAcc - tDec;
    if (vc >= f64Max(v0d, v1d) - 1e-9 && vc <= vmax + 1e-9 && tAcc >= -1e-9 && tDec >= -1e-9 && tCruise >= -1e-9) {
      const ca: f64 = f64Max(0.0, tAcc);
      const cd: f64 = f64Max(0.0, tDec);
      const cc: f64 = f64Max(0.0, tSync - ca - cd);
      store<f64>(base + OFF_T_ACC, ca);
      store<f64>(base + OFF_T_CRUISE, cc);
      store<f64>(base + OFF_T_DEC, cd);
      store<f64>(base + OFF_T_TOTAL, tSync);
      store<f64>(base + OFF_V_CRUISE, dir * f64Min(vmax, f64Max(0.0, vc)));
      store<f64>(base + OFF_A_ACC, ca > 1e-12 ? dir * amax : 0.0);
      store<f64>(base + OFF_A_DEC, cd > 1e-12 ? -dir * amax : 0.0);
      return;
    }
  }

  // Fallback for non-zero boundary speeds requiring lower cruise/valley or scaled accel:
  // If v0 == 0 and v1 == 0, uniform time scaling guarantees |v'| <= vmax/s and |a'| <= amax/s^2.
  if (v0d < 1e-12 && v1d < 1e-12 && tOrig > 1e-12) {
    const s: f64 = tOrig / tSync;
    store<f64>(base + OFF_T_ACC, load<f64>(base + OFF_T_ACC) / s);
    store<f64>(base + OFF_T_CRUISE, load<f64>(base + OFF_T_CRUISE) / s);
    store<f64>(base + OFF_T_DEC, load<f64>(base + OFF_T_DEC) / s);
    store<f64>(base + OFF_T_TOTAL, tSync);
    store<f64>(base + OFF_V_CRUISE, load<f64>(base + OFF_V_CRUISE) * s);
    store<f64>(base + OFF_A_ACC, load<f64>(base + OFF_A_ACC) * s * s);
    store<f64>(base + OFF_A_DEC, load<f64>(base + OFF_A_DEC) * s * s);
    return;
  }

  // Linear-cruise-valley fallback with bounded acceleration
  const vAvg: f64 = dist / tSync;
  const tHalf: f64 = 0.5 * tSync;
  const a1: f64 = (vAvg - v0d) / f64Max(1e-9, tHalf);
  const a2: f64 = (v1d - vAvg) / f64Max(1e-9, tHalf);
  store<f64>(base + OFF_T_ACC, tHalf);
  store<f64>(base + OFF_T_CRUISE, 0.0);
  store<f64>(base + OFF_T_DEC, tHalf);
  store<f64>(base + OFF_T_TOTAL, tSync);
  store<f64>(base + OFF_V_CRUISE, dir * vAvg);
  store<f64>(base + OFF_A_ACC, dir * a1);
  store<f64>(base + OFF_A_DEC, dir * a2);
}

export function evalProfileAt(base: usize, t: f64): void {
  const q0: f64 = load<f64>(base + OFF_Q0);
  const q1: f64 = load<f64>(base + OFF_Q1);
  const v0: f64 = load<f64>(base + OFF_V0);
  const v1: f64 = load<f64>(base + OFF_V1);
  const tAcc: f64 = load<f64>(base + OFF_T_ACC);
  const tCruise: f64 = load<f64>(base + OFF_T_CRUISE);
  const tDec: f64 = load<f64>(base + OFF_T_DEC);
  const tTotal: f64 = load<f64>(base + OFF_T_TOTAL);
  const vCruise: f64 = load<f64>(base + OFF_V_CRUISE);
  const aAcc: f64 = load<f64>(base + OFF_A_ACC);
  const aDec: f64 = load<f64>(base + OFF_A_DEC);

  if (t <= 0.0 || tTotal <= 1e-12) {
    store<f64>(EVAL_PTR, q0);
    store<f64>(EVAL_PTR + 8, v0);
    store<f64>(EVAL_PTR + 16, tTotal > 1e-12 ? aAcc : 0.0);
    return;
  }
  if (t >= tTotal) {
    store<f64>(EVAL_PTR, q1);
    store<f64>(EVAL_PTR + 8, v1);
    store<f64>(EVAL_PTR + 16, 0.0);
    return;
  }

  let pos: f64 = q0;
  let vel: f64 = v0;
  let acc: f64 = 0.0;

  if (t <= tAcc) {
    pos = q0 + v0 * t + 0.5 * aAcc * t * t;
    vel = v0 + aAcc * t;
    acc = aAcc;
  } else {
    const qAccEnd: f64 = q0 + v0 * tAcc + 0.5 * aAcc * tAcc * tAcc;
    const t2: f64 = t - tAcc;
    if (t2 <= tCruise) {
      pos = qAccEnd + vCruise * t2;
      vel = vCruise;
      acc = 0.0;
    } else {
      const qCruiseEnd: f64 = qAccEnd + vCruise * tCruise;
      const t3: f64 = t2 - tCruise;
      pos = qCruiseEnd + vCruise * t3 + 0.5 * aDec * t3 * t3;
      vel = vCruise + aDec * t3;
      acc = tDec > 1e-12 ? aDec : 0.0;
    }
  }

  store<f64>(EVAL_PTR, pos);
  store<f64>(EVAL_PTR + 8, vel);
  store<f64>(EVAL_PTR + 16, acc);
}

// Plans a single synchronized multi-axis point-to-point move across `numAxes` axes.
// Inputs are read from flat arrays in memory or passed via helper setters.
const IN_Q0: usize = memory.data(MAX_AXES * 8);
const IN_Q1: usize = memory.data(MAX_AXES * 8);
const IN_V0: usize = memory.data(MAX_AXES * 8);
const IN_V1: usize = memory.data(MAX_AXES * 8);
const IN_VMAX: usize = memory.data(MAX_AXES * 8);
const IN_AMAX: usize = memory.data(MAX_AXES * 8);

export function setAxisInput(axis: i32, q0: f64, q1: f64, v0: f64, v1: f64, vmax: f64, amax: f64): void {
  const off: usize = <usize>axis << 3;
  store<f64>(IN_Q0 + off, q0);
  store<f64>(IN_Q1 + off, q1);
  store<f64>(IN_V0 + off, v0);
  store<f64>(IN_V1 + off, v1);
  store<f64>(IN_VMAX + off, vmax);
  store<f64>(IN_AMAX + off, amax);
}

export function planSynchronizedMove(numAxes: i32): f64 {
  let tSync: f64 = 0.0;
  for (let a: i32 = 0; a < numAxes; a++) {
    const off: usize = <usize>a << 3;
    const tAxis: f64 = planAxisMinTimeAt(
      axisBase(a),
      load<f64>(IN_Q0 + off),
      load<f64>(IN_Q1 + off),
      load<f64>(IN_V0 + off),
      load<f64>(IN_V1 + off),
      load<f64>(IN_VMAX + off),
      load<f64>(IN_AMAX + off)
    );
    if (tAxis > tSync) tSync = tAxis;
  }
  for (let a: i32 = 0; a < numAxes; a++) {
    rescaleAxisToDurationAt(axisBase(a), tSync);
  }
  return tSync;
}

export function evalCurrentAxis(axis: i32, t: f64): void {
  evalProfileAt(axisBase(axis), t);
}

export function getAxisTotalTime(axis: i32): f64 {
  return load<f64>(axisBase(axis) + OFF_T_TOTAL);
}

export function getAxisVPeak(axis: i32): f64 {
  return load<f64>(axisBase(axis) + OFF_V_CRUISE);
}

export function commitMoveToPhase(phase: i32, numAxes: i32, tStart: f64, duration: f64): f64 {
  store<f64>(PHASE_TS_PTR + (<usize>phase << 3), tStart);
  const tEnd: f64 = tStart + duration;
  store<f64>(PHASE_TS_PTR + (<usize>(phase + 1) << 3), tEnd);
  for (let a: i32 = 0; a < numAxes; a++) {
    const src: usize = axisBase(a);
    const dst: usize = phaseAxisBase(phase, a);
    for (let k: i32 = 0; k < AXIS_F64S; k++) {
      const byteOff: usize = <usize>k << 3;
      store<f64>(dst + byteOff, load<f64>(src + byteOff));
    }
  }
  return tEnd;
}

// Evaluates global trajectory across the 7-phase schedule at global timestamp `tGlobal`.
export function evalScheduledPhase(numAxes: i32, axis: i32, tGlobal: f64): void {
  let phase: i32 = NUM_PHASES - 1;
  for (let p: i32 = 0; p < NUM_PHASES; p++) {
    const tEnd: f64 = load<f64>(PHASE_TS_PTR + (<usize>(p + 1) << 3));
    if (tGlobal <= tEnd || p == NUM_PHASES - 1) {
      phase = p;
      break;
    }
  }
  const tStart: f64 = load<f64>(PHASE_TS_PTR + (<usize>phase << 3));
  evalProfileAt(phaseAxisBase(phase, axis), tGlobal - tStart);
}
