// 3D & 6D Spatial Vector Algebra using Wasm SIMD128 (f32x4)
// Each 6D spatial vector (twist, accel, or wrench) is packed as 32 bytes:
//   [0..15]  = angular part (wx, wy, wz, 0)
//   [16..31] = linear part  (vx, vy, vz, 0)

export const NUM_BODIES: i32 = 12;

@inline
export function vec3Make(x: f32, y: f32, z: f32): v128 {
  return f32x4(x, y, z, 0.0);
}

@inline
export function vec3Dot(a: v128, b: v128): f32 {
  const p = f32x4.mul(a, b);
  return f32x4.extract_lane(p, 0) + f32x4.extract_lane(p, 1) + f32x4.extract_lane(p, 2);
}

@inline
export function vec3Cross(a: v128, b: v128): v128 {
  // a_yzx * b_zxy - a_zxy * b_yzx using SIMD128 shuffles
  const a_yzx = i32x4.shuffle(a, a, 1, 2, 0, 3);
  const b_zxy = i32x4.shuffle(b, b, 2, 0, 1, 3);
  const a_zxy = i32x4.shuffle(a, a, 2, 0, 1, 3);
  const b_yzx = i32x4.shuffle(b, b, 1, 2, 0, 3);
  return f32x4.sub(f32x4.mul(a_yzx, b_zxy), f32x4.mul(a_zxy, b_yzx));
}

// Multiply 3x3 row-major matrix (stored as 3 padded f32x4 rows at matPtr) by 3-vector v
@inline
export function mat3MulVec(matPtr: usize, v: v128): v128 {
  const r0 = v128.load(matPtr);
  const r1 = v128.load(matPtr + 16);
  const r2 = v128.load(matPtr + 32);
  const d0 = vec3Dot(r0, v);
  const d1 = vec3Dot(r1, v);
  const d2 = vec3Dot(r2, v);
  return f32x4(d0, d1, d2, 0.0);
}

// Multiply transpose of 3x3 row-major matrix (3 padded f32x4 rows) by 3-vector v
@inline
export function mat3TMulVec(matPtr: usize, v: v128): v128 {
  const r0 = v128.load(matPtr);
  const r1 = v128.load(matPtr + 16);
  const r2 = v128.load(matPtr + 32);
  const vx = f32x4.splat(f32x4.extract_lane(v, 0));
  const vy = f32x4.splat(f32x4.extract_lane(v, 1));
  const vz = f32x4.splat(f32x4.extract_lane(v, 2));
  return f32x4.add(f32x4.add(f32x4.mul(r0, vx), f32x4.mul(r1, vy)), f32x4.mul(r2, vz));
}

// Build 3x3 rotation matrix E for child frame relative to parent frame:
// axisKind: 0 = Rx(q), 1 = Ry(q), 2 = Rz(q) (transpose of passive rotation, Featherstone X_J)
export function writeJointRot(outMatPtr: usize, axisKind: i32, q: f32): void {
  const c = Mathf.cos(q);
  const s = Mathf.sin(q);
  if (axisKind == 0) {
    v128.store(outMatPtr, f32x4(1.0, 0.0, 0.0, 0.0));
    v128.store(outMatPtr + 16, f32x4(0.0, c, s, 0.0));
    v128.store(outMatPtr + 32, f32x4(0.0, -s, c, 0.0));
  } else if (axisKind == 1) {
    v128.store(outMatPtr, f32x4(c, 0.0, -s, 0.0));
    v128.store(outMatPtr + 16, f32x4(0.0, 1.0, 0.0, 0.0));
    v128.store(outMatPtr + 32, f32x4(s, 0.0, c, 0.0));
  } else {
    v128.store(outMatPtr, f32x4(c, s, 0.0, 0.0));
    v128.store(outMatPtr + 16, f32x4(-s, c, 0.0, 0.0));
    v128.store(outMatPtr + 32, f32x4(0.0, 0.0, 1.0, 0.0));
  }
}

// Write E_total = E_joint * E_tree (both 3x3 row-major padded)
export function mat3MulMat3(outPtr: usize, aPtr: usize, bPtr: usize): void {
  const b0 = v128.load(bPtr);
  const b1 = v128.load(bPtr + 16);
  const b2 = v128.load(bPtr + 32);
  for (let r: i32 = 0; r < 3; r++) {
    const ar = v128.load(aPtr + (<usize>r << 4));
    const a0 = f32x4.splat(f32x4.extract_lane(ar, 0));
    const a1 = f32x4.splat(f32x4.extract_lane(ar, 1));
    const a2 = f32x4.splat(f32x4.extract_lane(ar, 2));
    const row = f32x4.add(f32x4.add(f32x4.mul(a0, b0), f32x4.mul(a1, b1)), f32x4.mul(a2, b2));
    v128.store(outPtr + (<usize>r << 4), row);
  }
}
