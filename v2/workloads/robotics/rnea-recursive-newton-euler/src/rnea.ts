import {
  NUM_BODIES,
  vec3Make,
  vec3Cross,
  mat3MulVec,
  mat3TMulVec,
  writeJointRot,
  mat3MulMat3,
} from "./spatial";

// Static aligned buffers (no dynamic heap allocation -> 100% deterministic & idempotent)
// Each 6D spatial vector = 32 bytes (2 x v128: angular + linear)
// Each 3x3 padded matrix = 48 bytes (3 x v128)
const PARENT_BUF = memory.data(48); // 12 * i32
const AXIS_BUF = memory.data(48);   // 12 * i32 (0=X, 1=Y, 2=Z)
const MASS_BUF = memory.data(48);   // 12 * f32

const R_TREE_BUF = memory.data(NUM_BODIES * 16);   // 12 * v128 link translation r
const COM_BUF = memory.data(NUM_BODIES * 16);      // 12 * v128 center of mass c
const E_TREE_BUF = memory.data(NUM_BODIES * 48);   // 12 * mat3 fixed tree rotation
const IC_BUF = memory.data(NUM_BODIES * 48);       // 12 * mat3 rotational inertia about origin

const E_LAM_BUF = memory.data(NUM_BODIES * 48);    // 12 * mat3 runtime X_lambda rotation
const E_J_TMP = memory.data(48);

const VEL_BUF = memory.data(NUM_BODIES * 32);      // 12 * 6D spatial velocity v_i
const ACC_BUF = memory.data(NUM_BODIES * 32);      // 12 * 6D spatial accel a_i
const FRC_BUF = memory.data(NUM_BODIES * 32);      // 12 * 6D spatial net wrench f_i
const FEXT_BUF = memory.data(NUM_BODIES * 32);     // 12 * 6D external wrench f_ext_i

export const Q_BUF = memory.data(NUM_BODIES * 4);
export const QD_BUF = memory.data(NUM_BODIES * 4);
export const QDD_BUF = memory.data(NUM_BODIES * 4);
export const TAU_BUF = memory.data(NUM_BODIES * 4);

function setMat3Ident(ptr: usize): void {
  v128.store(ptr, f32x4(1.0, 0.0, 0.0, 0.0));
  v128.store(ptr + 16, f32x4(0.0, 1.0, 0.0, 0.0));
  v128.store(ptr + 32, f32x4(0.0, 0.0, 1.0, 0.0));
}

function setInertiaDiag(ptr: usize, m: f32, com: v128, ixx: f32, iyy: f32, izz: f32): void {
  // Parallel-axis shift I_o = I_c + m * ((c.c)*I - c*c^T)
  const cx = f32x4.extract_lane(com, 0);
  const cy = f32x4.extract_lane(com, 1);
  const cz = f32x4.extract_lane(com, 2);
  const c2 = cx * cx + cy * cy + cz * cz;
  v128.store(ptr, f32x4(ixx + m * (c2 - cx * cx), -m * cx * cy, -m * cx * cz, 0.0));
  v128.store(ptr + 16, f32x4(-m * cy * cx, iyy + m * (c2 - cy * cy), -m * cy * cz, 0.0));
  v128.store(ptr + 32, f32x4(-m * cz * cx, -m * cz * cy, izz + m * (c2 - cz * cz), 0.0));
}

// Configure a 12-DOF quadruped kinematic tree (4 legs x 3 joints: hip-abduction, hip-pitch, knee-pitch)
export function initQuadrupedModel(): void {
  const hipX: StaticArray<f32> = [0.28, 0.28, -0.28, -0.28];
  const hipY: StaticArray<f32> = [0.14, -0.14, 0.14, -0.14];

  for (let leg: i32 = 0; leg < 4; leg++) {
    const b0 = leg * 3;
    const b1 = b0 + 1;
    const b2 = b0 + 2;

    // Joint 0: Hip Abduction (X-axis), attached to world/trunk (-1)
    store<i32>(PARENT_BUF + (<usize>b0 << 2), -1);
    store<i32>(AXIS_BUF + (<usize>b0 << 2), 0);
    store<f32>(MASS_BUF + (<usize>b0 << 2), 1.45);
    v128.store(R_TREE_BUF + (<usize>b0 << 4), vec3Make(hipX[leg], hipY[leg], 0.0));
    const c0 = vec3Make(0.0, (leg & 1) == 0 ? 0.04 : -0.04, -0.01);
    v128.store(COM_BUF + (<usize>b0 << 4), c0);
    setMat3Ident(E_TREE_BUF + <usize>b0 * 48);
    setInertiaDiag(IC_BUF + <usize>b0 * 48, 1.45, c0, 0.008, 0.011, 0.009);

    // Joint 1: Hip Pitch (Y-axis thigh), child of b0
    store<i32>(PARENT_BUF + (<usize>b1 << 2), b0);
    store<i32>(AXIS_BUF + (<usize>b1 << 2), 1);
    store<f32>(MASS_BUF + (<usize>b1 << 2), 2.15);
    v128.store(R_TREE_BUF + (<usize>b1 << 4), vec3Make(0.0, (leg & 1) == 0 ? 0.085 : -0.085, 0.0));
    const c1 = vec3Make(0.0, 0.0, -0.14);
    v128.store(COM_BUF + (<usize>b1 << 4), c1);
    setMat3Ident(E_TREE_BUF + <usize>b1 * 48);
    setInertiaDiag(IC_BUF + <usize>b1 * 48, 2.15, c1, 0.024, 0.022, 0.007);

    // Joint 2: Knee Pitch (Y-axis shank), child of b1
    store<i32>(PARENT_BUF + (<usize>b2 << 2), b1);
    store<i32>(AXIS_BUF + (<usize>b2 << 2), 1);
    store<f32>(MASS_BUF + (<usize>b2 << 2), 0.95);
    v128.store(R_TREE_BUF + (<usize>b2 << 4), vec3Make(0.0, 0.0, -0.28));
    const c2 = vec3Make(0.0, 0.0, -0.13);
    v128.store(COM_BUF + (<usize>b2 << 4), c2);
    setMat3Ident(E_TREE_BUF + <usize>b2 * 48);
    setInertiaDiag(IC_BUF + <usize>b2 * 48, 0.95, c2, 0.014, 0.014, 0.003);
  }
}

export function clearExternalWrenches(): void {
  memory.fill(FEXT_BUF, 0, <usize>(NUM_BODIES * 32));
}

export function setExternalForce(bodyIdx: i32, fx: f32, fy: f32, fz: f32, nx: f32, ny: f32, nz: f32): void {
  const off = <usize>bodyIdx << 5;
  v128.store(FEXT_BUF + off, vec3Make(nx, ny, nz));
  v128.store(FEXT_BUF + off + 16, vec3Make(fx, fy, fz));
}

@inline
function unitAxisVec(axisKind: i32): v128 {
  if (axisKind == 0) return f32x4(1.0, 0.0, 0.0, 0.0);
  if (axisKind == 1) return f32x4(0.0, 1.0, 0.0, 0.0);
  return f32x4(0.0, 0.0, 1.0, 0.0);
}

// Compute Spatial Inertia * Motion: f = [I_o * w + m*(c x a_lin); m*(a_lin - c x w)]
@inline
function mulSpatialInertia(i: i32, w: v128, v: v128): v128[] {
  const m = load<f32>(MASS_BUF + (<usize>i << 2));
  const vm = f32x4.splat(m);
  const c = v128.load(COM_BUF + (<usize>i << 4));
  const Io = IC_BUF + <usize>i * 48;

  const ang = f32x4.add(mat3MulVec(Io, w), f32x4.mul(vm, vec3Cross(c, v)));
  const lin = f32x4.mul(vm, f32x4.sub(v, vec3Cross(c, w)));
  return [ang, lin];
}

// Execute Featherstone 2-pass RNEA in O(N)
export function evaluateRnea(): void {
  // Base frame velocity = 0, spatial acceleration = [0; 0, 0, +9.81] for gravity compensation
  const baseW = vec3Make(0.0, 0.0, 0.0);
  const baseV = vec3Make(0.0, 0.0, 0.0);
  const baseAw = vec3Make(0.0, 0.0, 0.0);
  const baseAv = vec3Make(0.0, 0.0, 9.81);

  // Pass 1: Outward kinematics & inertial wrench
  for (let i: i32 = 0; i < NUM_BODIES; i++) {
    const p = load<i32>(PARENT_BUF + (<usize>i << 2));
    const axis = load<i32>(AXIS_BUF + (<usize>i << 2));
    const q = load<f32>(Q_BUF + (<usize>i << 2));
    const qd = load<f32>(QD_BUF + (<usize>i << 2));
    const qdd = load<f32>(QDD_BUF + (<usize>i << 2));

    const ePtr = E_LAM_BUF + <usize>i * 48;
    writeJointRot(E_J_TMP, axis, q);
    mat3MulMat3(ePtr, E_J_TMP, E_TREE_BUF + <usize>i * 48);

    const sAxis = unitAxisVec(axis);
    const vJ_w = f32x4.mul(sAxis, f32x4.splat(qd));
    const aJ_w = f32x4.mul(sAxis, f32x4.splat(qdd));

    let pw = baseW;
    let pv = baseV;
    let paw = baseAw;
    let pav = baseAv;
    if (p >= 0) {
      const pOff = <usize>p << 5;
      pw = v128.load(VEL_BUF + pOff);
      pv = v128.load(VEL_BUF + pOff + 16);
      paw = v128.load(ACC_BUF + pOff);
      pav = v128.load(ACC_BUF + pOff + 16);
    }

    const r = v128.load(R_TREE_BUF + (<usize>i << 4));
    // Spatial motion transform X_lambda * v_p: w_i = E*pw, v_i = E*(pv - r x pw)
    const vw = f32x4.add(mat3MulVec(ePtr, pw), vJ_w);
    const vv = mat3MulVec(ePtr, f32x4.sub(pv, vec3Cross(r, pw)));

    // Spatial acceleration: a_i = X_lambda * a_p + S*qdd + v_i x (S*qd)
    const aw_x = mat3MulVec(ePtr, paw);
    const av_x = mat3MulVec(ePtr, f32x4.sub(pav, vec3Cross(r, paw)));
    const aw = f32x4.add(f32x4.add(aw_x, aJ_w), vec3Cross(vw, vJ_w));
    const av = f32x4.add(av_x, vec3Cross(vv, vJ_w));

    const off = <usize>i << 5;
    v128.store(VEL_BUF + off, vw);
    v128.store(VEL_BUF + off + 16, vv);
    v128.store(ACC_BUF + off, aw);
    v128.store(ACC_BUF + off + 16, av);

    // f_i = I_i * a_i + v_i x* (I_i * v_i) - f_ext_i
    const m = load<f32>(MASS_BUF + (<usize>i << 2));
    const vm = f32x4.splat(m);
    const c = v128.load(COM_BUF + (<usize>i << 4));
    const Io = IC_BUF + <usize>i * 48;

    const Ia_w = f32x4.add(mat3MulVec(Io, aw), f32x4.mul(vm, vec3Cross(c, av)));
    const Ia_v = f32x4.mul(vm, f32x4.sub(av, vec3Cross(c, aw)));

    const Iv_w = f32x4.add(mat3MulVec(Io, vw), f32x4.mul(vm, vec3Cross(c, vv)));
    const Iv_v = f32x4.mul(vm, f32x4.sub(vv, vec3Cross(c, vw)));

    // v x* (I*v) = [vw x Iv_w + vv x Iv_v; vw x Iv_v]
    const cor_n = f32x4.add(vec3Cross(vw, Iv_w), vec3Cross(vv, Iv_v));
    const cor_f = vec3Cross(vw, Iv_v);

    const ext_n = v128.load(FEXT_BUF + off);
    const ext_f = v128.load(FEXT_BUF + off + 16);

    const fn_net = f32x4.sub(f32x4.add(Ia_w, cor_n), ext_n);
    const ff_net = f32x4.sub(f32x4.add(Ia_v, cor_f), ext_f);

    v128.store(FRC_BUF + off, fn_net);
    v128.store(FRC_BUF + off + 16, ff_net);
  }

  // Pass 2: Inward wrench propagation & joint torque projection
  for (let i: i32 = NUM_BODIES - 1; i >= 0; i--) {
    const axis = load<i32>(AXIS_BUF + (<usize>i << 2));
    const off = <usize>i << 5;
    const fn = v128.load(FRC_BUF + off);
    const ff = v128.load(FRC_BUF + off + 16);

    // tau_i = S_i^T * f_i (extract lane corresponding to revolute axis 0,1,2)
    let tau: f32 = 0.0;
    if (axis == 0) tau = f32x4.extract_lane(fn, 0);
    else if (axis == 1) tau = f32x4.extract_lane(fn, 1);
    else tau = f32x4.extract_lane(fn, 2);
    store<f32>(TAU_BUF + (<usize>i << 2), tau);

    const p = load<i32>(PARENT_BUF + (<usize>i << 2));
    if (p >= 0) {
      const ePtr = E_LAM_BUF + <usize>i * 48;
      const r = v128.load(R_TREE_BUF + (<usize>i << 4));
      const Et_f = mat3TMulVec(ePtr, ff);
      const Et_n = f32x4.add(mat3TMulVec(ePtr, fn), vec3Cross(r, Et_f));

      const pOff = <usize>p << 5;
      const p_fn = f32x4.add(v128.load(FRC_BUF + pOff), Et_n);
      const p_ff = f32x4.add(v128.load(FRC_BUF + pOff + 16), Et_f);
      v128.store(FRC_BUF + pOff, p_fn);
      v128.store(FRC_BUF + pOff + 16, p_ff);
    }
  }
}
