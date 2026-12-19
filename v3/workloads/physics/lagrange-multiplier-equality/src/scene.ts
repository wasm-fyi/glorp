import {
  BODY_PTR,
  BODY_STRIDE_F64,
  JOINT_PTR,
  JOINT_STRIDE_BYTES,
  MAX_BODIES,
  MAX_JOINTS,
  setBodyF64,
} from "./arena";

export const JOINT_DIST: i32 = 0;
export const JOINT_BALL3: i32 = 1;
export const JOINT_HINGE5: i32 = 2;

export class SceneCounts {
  bodies: i32 = 0;
  joints: i32 = 0;
  rows: i32 = 0;
}

export const gCounts = new SceneCounts();

function initBody(
  idx: i32,
  px: f64,
  py: f64,
  pz: f64,
  mass: f64,
  radius: f64
): void {
  const base = BODY_PTR + <usize>(idx * BODY_STRIDE_F64 * 8);
  memory.fill(base, 0, <usize>(BODY_STRIDE_F64 * 8));
  setBodyF64(idx, 0, px);
  setBodyF64(idx, 1, py);
  setBodyF64(idx, 2, pz);
  setBodyF64(idx, 6, 1.0); // identity quaternion w=1

  if (mass <= 0.0) {
    // Static anchor body
    setBodyF64(idx, 13, 0.0);
    setBodyF64(idx, 14, 0.0);
    setBodyF64(idx, 15, 0.0);
    setBodyF64(idx, 16, 0.0);
  } else {
    const invM = 1.0 / mass;
    const inertia = 0.4 * mass * radius * radius;
    const invI = 1.0 / inertia;
    setBodyF64(idx, 13, invM);
    setBodyF64(idx, 14, invI);
    setBodyF64(idx, 15, invI * 1.15);
    setBodyF64(idx, 16, invI * 0.9);
  }
}

function addJoint(
  bodyA: i32,
  bodyB: i32,
  jType: i32,
  ax: f64,
  ay: f64,
  az: f64,
  bx: f64,
  by: f64,
  bz: f64,
  axisAx: f64,
  axisAy: f64,
  axisAz: f64,
  axisBx: f64,
  axisBy: f64,
  axisBz: f64,
  targetDist: f64
): void {
  const j = gCounts.joints;
  if (j >= MAX_JOINTS) return;
  const ptr = JOINT_PTR + <usize>(j * JOINT_STRIDE_BYTES);
  const rowCount = jType == JOINT_DIST ? 1 : (jType == JOINT_BALL3 ? 3 : 5);
  store<i32>(ptr + 0, bodyA);
  store<i32>(ptr + 4, bodyB);
  store<i32>(ptr + 8, jType);
  store<i32>(ptr + 12, gCounts.rows);
  store<i32>(ptr + 16, rowCount);

  store<f64>(ptr + 24, ax);
  store<f64>(ptr + 32, ay);
  store<f64>(ptr + 40, az);
  store<f64>(ptr + 48, bx);
  store<f64>(ptr + 56, by);
  store<f64>(ptr + 64, bz);
  store<f64>(ptr + 72, axisAx);
  store<f64>(ptr + 80, axisAy);
  store<f64>(ptr + 88, axisAz);
  store<f64>(ptr + 96, axisBx);
  store<f64>(ptr + 104, axisBy);
  store<f64>(ptr + 112, axisBz);
  store<f64>(ptr + 120, targetDist);

  gCounts.joints = j + 1;
  gCounts.rows += rowCount;
}

/**
 * Scenario 0: 3D Articulated Truss Bridge + Stewart Hexapod Platform (closed-loop linkages).
 * Combines 3-DOF ball-socket joints, 5-DOF revolute hinges, and rigid distance struts.
 */
export function buildHexapodTrussScene(): void {
  gCounts.bodies = 0;
  gCounts.joints = 0;
  gCounts.rows = 0;

  // Body 0: fixed ground frame
  initBody(0, 0.0, 0.0, 0.0, 0.0, 1.0);
  // Body 1: top hexapod platform
  initBody(1, 0.0, 2.4, 0.0, 12.0, 1.2);
  // Bodies 2..7: 6 intermediate Stewart leg links
  for (let i: i32 = 0; i < 6; i++) {
    const ang = (<f64>i) * (Math.PI / 3.0);
    const rx = 1.4 * Math.cos(ang);
    const rz = 1.4 * Math.sin(ang);
    initBody(2 + i, rx, 1.2, rz, 2.5, 0.35);
    // Initial small spin perturbation
    setBodyF64(2 + i, 11, 0.25 * Math.sin(ang));
  }

  // Connect 6 Stewart legs: ground->leg (ball3), leg->platform (dist/ball3 mixed)
  for (let i: i32 = 0; i < 6; i++) {
    const angB = (<f64>i) * (Math.PI / 3.0);
    const angT = angB + 0.35;
    const gx = 1.8 * Math.cos(angB);
    const gz = 1.8 * Math.sin(angB);
    const px = 1.05 * Math.cos(angT);
    const pz = 1.05 * Math.sin(angT);
    const legIdx = 2 + i;
    const lx = 1.4 * Math.cos(angB);
    const lz = 1.4 * Math.sin(angB);

    addJoint(0, legIdx, JOINT_BALL3, gx, 0.0, gz, gx - lx, -1.2, gz - lz, 1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0);
    // Upper link via distance + cross-bracing
    const dx = px - lx;
    const dy = 2.4 - 1.2;
    const dz = pz - lz;
    const len = Math.sqrt(dx * dx + dy * dy + dz * dz);
    addJoint(legIdx, 1, JOINT_DIST, 0.0, 0.6, 0.0, px, 0.0, pz, 0.0, 1.0, 0.0, 0.0, 1.0, 0.0, len * 0.85);
  }

  // Bodies 8..27: 20-link spatial pantograph / closed-loop robotic chain attached to platform
  let prev = 1;
  for (let k: i32 = 0; k < 20; k++) {
    const bIdx = 8 + k;
    const x = 0.75 * (<f64>(k + 1));
    const y = 2.4 - 0.12 * (<f64>k) + 0.08 * Math.sin(0.5 * <f64>k);
    const z = 0.3 * Math.cos(0.4 * <f64>k);
    initBody(bIdx, x, y, z, 1.6, 0.3);
    setBodyF64(bIdx, 7, 0.15 * Math.sin(<f64>k));

    if ((k & 1) == 0) {
      addJoint(prev, bIdx, JOINT_HINGE5, 0.375, 0.0, 0.0, -0.375, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 0.0);
    } else {
      addJoint(prev, bIdx, JOINT_BALL3, 0.375, 0.0, 0.0, -0.375, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0);
    }
    // Diagonal stiffening distance rods every 2 links to create closed loops
    if (k >= 2 && (k & 1) == 0) {
      const anchor = bIdx - 2;
      const ax = bodyPos(anchor, 0);
      const ay = bodyPos(anchor, 1);
      const az = bodyPos(anchor, 2);
      const d = Math.sqrt((x - ax) * (x - ax) + (y - ay) * (y - ay) + (z - az) * (z - az));
      addJoint(anchor, bIdx, JOINT_DIST, 0.0, 0.25, 0.0, 0.0, 0.25, 0.0, 1.0, 0.0, 0.0, 1.0, 0.0, 0.0, d);
    }
    prev = bIdx;
  }

  gCounts.bodies = 28;
}

/**
 * Scenario 1: Double closed-loop 4-bar + ladder suspension bridge (36 bodies, high constraint coupling).
 */
export function buildBridgeLadderScene(): void {
  gCounts.bodies = 0;
  gCounts.joints = 0;
  gCounts.rows = 0;

  // Left & right fixed abutments
  initBody(0, 0.0, 0.0, 0.0, 0.0, 1.0);
  initBody(1, 14.0, 0.0, 0.0, 0.0, 1.0);

  // 14 pairs of parallel deck/cable bodies (28 dynamic bodies: indices 2..29)
  for (let i: i32 = 0; i < 14; i++) {
    const x = 0.95 * (<f64>(i + 1));
    const sag = -0.35 * Math.sin(Math.PI * (<f64>(i + 1)) / 15.0);
    initBody(2 + i * 2, x, sag, -0.5, 2.2, 0.28);
    initBody(3 + i * 2, x, sag, 0.5, 2.2, 0.28);
  }
  gCounts.bodies = 30;

  // Cross-ties (ball3 + distance diagonal)
  for (let i: i32 = 0; i < 14; i++) {
    const l = 2 + i * 2;
    const r = 3 + i * 2;
    addJoint(l, r, JOINT_DIST, 0.0, 0.0, 0.2, 0.0, 0.0, -0.2, 1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.6);
    if (i == 0) {
      addJoint(0, l, JOINT_BALL3, 0.0, 0.0, -0.5, -0.475, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0);
      addJoint(0, r, JOINT_BALL3, 0.0, 0.0, 0.5, -0.475, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0);
    } else {
      const pl = 2 + (i - 1) * 2;
      const pr = 3 + (i - 1) * 2;
      addJoint(pl, l, JOINT_HINGE5, 0.475, 0.0, 0.0, -0.475, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 0.0);
      addJoint(pr, r, JOINT_BALL3, 0.475, 0.0, 0.0, -0.475, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0);
    }
  }
  // Anchor end to right abutment
  addJoint(28, 1, JOINT_DIST, 0.475, 0.0, 0.0, 0.0, 0.0, -0.5, 1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.5);
  addJoint(29, 1, JOINT_DIST, 0.475, 0.0, 0.0, 0.0, 0.0, 0.5, 1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.5);
}

@inline
function bodyPos(b: i32, c: i32): f64 {
  return load<f64>(BODY_PTR + <usize>(((b * BODY_STRIDE_F64 + c) << 3)));
}
