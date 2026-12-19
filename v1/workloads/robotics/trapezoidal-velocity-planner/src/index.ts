import {
  EVAL_PTR,
  MAX_AXES,
  NUM_PHASES,
  commitMoveToPhase,
  evalCurrentAxis,
  evalScheduledPhase,
  getAxisTotalTime,
  getPhaseTimestamp,
  planSynchronizedMove,
  setAxisInput,
} from "./planner";

@inline
function mix64(h: u64, v: u64): u64 {
  h ^= v;
  h *= 1099511628211;
  return h;
}

@inline
function quantizeF64(x: f64, scale: f64): u64 {
  let c: f64 = x;
  if (c > 1e6) c = 1e6;
  if (c < -1e6) c = -1e6;
  return <u64>(<i64>Math.round(c * scale));
}

@inline
function getF64(ptr: usize, idx: i32): f64 {
  return load<f64>(ptr + (<usize>idx << 3));
}

@inline
function setF64(ptr: usize, idx: i32, v: f64): void {
  store<f64>(ptr + (<usize>idx << 3), v);
}

function verifyMoveInvariants(
  numAxes: i32,
  tSync: f64,
  q1Ptr: usize,
  v1Ptr: usize,
  vmaxPtr: usize,
  amaxPtr: usize
): bool {
  const samples: i32 = 100;
  for (let a: i32 = 0; a < numAxes; a++) {
    const tAxis: f64 = getAxisTotalTime(a);
    if (Math.abs(tAxis - tSync) > 1e-6) return false;

    const vmax: f64 = getF64(vmaxPtr, a);
    const amax: f64 = getF64(amaxPtr, a);
    let prevQ: f64 = 0.0;
    let prevV: f64 = 0.0;
    const dt: f64 = tSync / <f64>samples;
    for (let s: i32 = 0; s <= samples; s++) {
      const t: f64 = tSync * <f64>s / <f64>samples;
      evalCurrentAxis(a, t);
      const q: f64 = load<f64>(EVAL_PTR);
      const v: f64 = load<f64>(EVAL_PTR + 8);
      const acc: f64 = load<f64>(EVAL_PTR + 16);

      if (Math.abs(v) > vmax + 1e-5) return false;
      if (Math.abs(acc) > amax + 1e-4) return false;
      if (s > 0 && dt > 1e-9) {
        if (Math.abs(v - prevV) > amax * dt + 1e-3) return false;
        if (Math.abs(q - prevQ) > vmax * dt + 1e-3) return false;
      }
      prevQ = q;
      prevV = v;
    }
    evalCurrentAxis(a, tSync);
    if (Math.abs(load<f64>(EVAL_PTR) - getF64(q1Ptr, a)) > 1e-5) return false;
    if (Math.abs(load<f64>(EVAL_PTR + 8) - getF64(v1Ptr, a)) > 1e-5) return false;
  }
  return true;
}

// 6-DOF articulated robot arm pick-and-place + CNC 7-phase contour cycle
const ARM_WAYPOINTS_PTR: usize = memory.data<f64>([
  0.00, -0.45, 0.80, 0.00, 0.35, 0.00,
  0.85, -0.15, 0.42, 0.25, 0.65, -0.40,
  0.85, 0.28, -0.12, 0.25, 0.85, -0.40,
  0.85, 0.28, -0.12, 0.25, 0.85, -0.40,
  0.85, -0.22, 0.55, 0.25, 0.60, -0.40,
  -1.15, -0.10, 0.35, -0.45, 0.72, 1.15,
  -1.15, 0.32, -0.08, -0.45, 0.90, 1.15,
  0.00, -0.45, 0.80, 0.00, 0.35, 0.00,
]);

const ARM_VMAX_PTR: usize = memory.data<f64>([2.2, 1.8, 2.4, 3.0, 2.8, 3.5]);
const ARM_AMAX_PTR: usize = memory.data<f64>([6.5, 5.2, 7.0, 9.0, 8.5, 11.0]);

// 4-axis CNC gantry milling 7-phase contour (X, Y, Z, Spindle-C)
const CNC_WAYPOINTS_PTR: usize = memory.data<f64>([
  0.00, 0.00, 0.25, 0.00,
  0.42, 0.18, 0.25, 0.00,
  0.42, 0.18, 0.02, 0.785398,
  1.15, 0.18, 0.02, 0.785398,
  1.15, 0.76, 0.02, 1.570796,
  0.42, 0.76, 0.02, 2.356194,
  0.42, 0.76, 0.28, 2.356194,
  0.00, 0.00, 0.28, 0.00,
]);

const CNC_VMAX_PTR: usize = memory.data<f64>([1.5, 1.5, 0.8, 4.0]);
const CNC_AMAX_PTR: usize = memory.data<f64>([4.5, 4.5, 3.2, 12.0]);

const Q0_TMP_PTR: usize = memory.data(MAX_AXES * 8);
const Q1_TMP_PTR: usize = memory.data(MAX_AXES * 8);
const VZ_TMP_PTR: usize = memory.data(MAX_AXES * 8);

const Q0_TEST_PTR: usize = memory.data<f64>([0.0, 2.5, -1.0]);
const Q1_TEST_PTR: usize = memory.data<f64>([3.2, -0.8, 0.45]);
const V0_TEST_PTR: usize = memory.data<f64>([0.4, -0.3, 0.25]);
const V1_TEST_PTR: usize = memory.data<f64>([0.7, -0.5, 0.10]);
const VM_TEST_PTR: usize = memory.data<f64>([1.8, 1.6, 1.4]);
const AM_TEST_PTR: usize = memory.data<f64>([5.0, 4.5, 4.0]);

export function benchmark(): u64 {
  let checksum: u64 = 14695981039346656037;

  // 1. 6-DOF robot arm 7-phase synchronized cycle
  let tCursor: f64 = 0.0;
  for (let p: i32 = 0; p < NUM_PHASES; p++) {
    for (let a: i32 = 0; a < 6; a++) {
      const q0: f64 = getF64(ARM_WAYPOINTS_PTR, p * 6 + a);
      const q1: f64 = getF64(ARM_WAYPOINTS_PTR, (p + 1) * 6 + a);
      setF64(Q0_TMP_PTR, a, q0);
      setF64(Q1_TMP_PTR, a, q1);
      setF64(VZ_TMP_PTR, a, 0.0);
      setAxisInput(a, q0, q1, 0.0, 0.0, getF64(ARM_VMAX_PTR, a), getF64(ARM_AMAX_PTR, a));
    }
    const tSync: f64 = planSynchronizedMove(6);
    if (!verifyMoveInvariants(6, getAxisTotalTime(0), Q1_TMP_PTR, VZ_TMP_PTR, ARM_VMAX_PTR, ARM_AMAX_PTR)) {
      return 0xDEAD000100000000 | <u64>p;
    }
    tCursor = commitMoveToPhase(p, 6, tCursor, p == 3 ? 0.18 : tSync);
    checksum = mix64(checksum, quantizeF64(tCursor, 65536.0));
  }

  const totalArmTime: f64 = getPhaseTimestamp(NUM_PHASES);
  const armSamples: i32 = 280;
  for (let s: i32 = 0; s <= armSamples; s++) {
    const tg: f64 = totalArmTime * <f64>s / <f64>armSamples;
    for (let a: i32 = 0; a < 6; a++) {
      evalScheduledPhase(6, a, tg);
      checksum = mix64(checksum, quantizeF64(load<f64>(EVAL_PTR), 65536.0));
      checksum = mix64(checksum, quantizeF64(load<f64>(EVAL_PTR + 8), 65536.0));
      checksum = mix64(checksum, quantizeF64(load<f64>(EVAL_PTR + 16), 4096.0));
    }
  }

  // 2. 4-axis CNC gantry 7-phase contour
  tCursor = 0.0;
  for (let p: i32 = 0; p < NUM_PHASES; p++) {
    for (let a: i32 = 0; a < 4; a++) {
      const q0: f64 = getF64(CNC_WAYPOINTS_PTR, p * 4 + a);
      const q1: f64 = getF64(CNC_WAYPOINTS_PTR, (p + 1) * 4 + a);
      setF64(Q1_TMP_PTR, a, q1);
      setF64(VZ_TMP_PTR, a, 0.0);
      setAxisInput(a, q0, q1, 0.0, 0.0, getF64(CNC_VMAX_PTR, a), getF64(CNC_AMAX_PTR, a));
    }
    const tSync: f64 = planSynchronizedMove(4);
    if (!verifyMoveInvariants(4, tSync, Q1_TMP_PTR, VZ_TMP_PTR, CNC_VMAX_PTR, CNC_AMAX_PTR)) {
      return 0xDEAD000200000000 | <u64>p;
    }
    tCursor = commitMoveToPhase(p, 4, tCursor, tSync);
    checksum = mix64(checksum, quantizeF64(tCursor, 65536.0));
  }

  const totalCncTime: f64 = getPhaseTimestamp(NUM_PHASES);
  const cncSamples: i32 = 220;
  for (let s: i32 = 0; s <= cncSamples; s++) {
    const tg: f64 = totalCncTime * <f64>s / <f64>cncSamples;
    for (let a: i32 = 0; a < 4; a++) {
      evalScheduledPhase(4, a, tg);
      checksum = mix64(checksum, quantizeF64(load<f64>(EVAL_PTR), 65536.0));
      checksum = mix64(checksum, quantizeF64(load<f64>(EVAL_PTR + 8), 65536.0));
    }
  }

  // 3. Asymmetric non-zero boundary velocity synchronized 3-axis test
  for (let a: i32 = 0; a < 3; a++) {
    setAxisInput(
      a,
      getF64(Q0_TEST_PTR, a),
      getF64(Q1_TEST_PTR, a),
      getF64(V0_TEST_PTR, a),
      getF64(V1_TEST_PTR, a),
      getF64(VM_TEST_PTR, a),
      getF64(AM_TEST_PTR, a)
    );
  }
  const tBlend: f64 = planSynchronizedMove(3);
  if (!verifyMoveInvariants(3, tBlend, Q1_TEST_PTR, V1_TEST_PTR, VM_TEST_PTR, AM_TEST_PTR)) {
    return 0xDEAD000300000000;
  }
  for (let s: i32 = 0; s <= 64; s++) {
    const t: f64 = tBlend * <f64>s / 64.0;
    for (let a: i32 = 0; a < 3; a++) {
      evalCurrentAxis(a, t);
      checksum = mix64(checksum, quantizeF64(load<f64>(EVAL_PTR), 65536.0));
      checksum = mix64(checksum, quantizeF64(load<f64>(EVAL_PTR + 8), 65536.0));
    }
  }

  return checksum;
}
