// 3D vector, matrix, and deterministic PRNG math helpers in static linear memory.

export const SCRATCH_MAT_A: usize = memory.data(64);
export const SCRATCH_MAT_B: usize = memory.data(64);
export const SCRATCH_MAT_MVP: usize = memory.data(64);

@inline
export function clampF32(v: f32, lo: f32, hi: f32): f32 {
  return Mathf.min(Mathf.max(v, lo), hi);
}

@inline
export function mat4Identity(ptr: usize): void {
  memory.fill(ptr, 0, 64);
  store<f32>(ptr + 0, 1.0);
  store<f32>(ptr + 20, 1.0);
  store<f32>(ptr + 40, 1.0);
  store<f32>(ptr + 60, 1.0);
}

export function mat4Perspective(
  ptr: usize,
  fovYRad: f32,
  aspect: f32,
  nearZ: f32,
  farZ: f32
): void {
  memory.fill(ptr, 0, 64);
  const f: f32 = 1.0 / Mathf.tan(fovYRad * 0.5);
  const nf: f32 = 1.0 / (nearZ - farZ);
  store<f32>(ptr + 0, f / aspect);
  store<f32>(ptr + 20, f);
  store<f32>(ptr + 40, (farZ + nearZ) * nf);
  store<f32>(ptr + 44, -1.0);
  store<f32>(ptr + 56, 2.0 * farZ * nearZ * nf);
}

export function mat4LookAt(
  ptr: usize,
  ex: f32, ey: f32, ez: f32,
  cx: f32, cy: f32, cz: f32,
  ux: f32, uy: f32, uz: f32
): void {
  let fx = ex - cx;
  let fy = ey - cy;
  let fz = ez - cz;
  let fl = Mathf.sqrt(fx * fx + fy * fy + fz * fz);
  if (fl > 1e-6) {
    const inv: f32 = 1.0 / fl;
    fx *= inv; fy *= inv; fz *= inv;
  }

  let sx = uy * fz - uz * fy;
  let sy = uz * fx - ux * fz;
  let sz = ux * fy - uy * fx;
  const sl = Mathf.sqrt(sx * sx + sy * sy + sz * sz);
  if (sl > 1e-6) {
    const inv: f32 = 1.0 / sl;
    sx *= inv; sy *= inv; sz *= inv;
  }

  const vx = fy * sz - fz * sy;
  const vy = fz * sx - fx * sz;
  const vz = fx * sy - fy * sx;

  store<f32>(ptr + 0, sx);
  store<f32>(ptr + 4, vx);
  store<f32>(ptr + 8, fx);
  store<f32>(ptr + 12, 0.0);

  store<f32>(ptr + 16, sy);
  store<f32>(ptr + 20, vy);
  store<f32>(ptr + 24, fy);
  store<f32>(ptr + 28, 0.0);

  store<f32>(ptr + 32, sz);
  store<f32>(ptr + 36, vz);
  store<f32>(ptr + 40, fz);
  store<f32>(ptr + 44, 0.0);

  store<f32>(ptr + 48, -(sx * ex + sy * ey + sz * ez));
  store<f32>(ptr + 52, -(vx * ex + vy * ey + vz * ez));
  store<f32>(ptr + 56, -(fx * ex + fy * ey + fz * ez));
  store<f32>(ptr + 60, 1.0);
}

export function mat4Mul(outPtr: usize, aPtr: usize, bPtr: usize): void {
  for (let col: usize = 0; col < 4; col++) {
    const bOff = col * 16;
    const b0 = load<f32>(bPtr + bOff + 0);
    const b1 = load<f32>(bPtr + bOff + 4);
    const b2 = load<f32>(bPtr + bOff + 8);
    const b3 = load<f32>(bPtr + bOff + 12);

    const aCol0 = v128.load(aPtr + 0);
    const aCol1 = v128.load(aPtr + 16);
    const aCol2 = v128.load(aPtr + 32);
    const aCol3 = v128.load(aPtr + 48);

    let res = f32x4.mul(aCol0, f32x4.splat(b0));
    res = f32x4.add(res, f32x4.mul(aCol1, f32x4.splat(b1)));
    res = f32x4.add(res, f32x4.mul(aCol2, f32x4.splat(b2)));
    res = f32x4.add(res, f32x4.mul(aCol3, f32x4.splat(b3)));
    v128.store(outPtr + bOff, res);
  }
}

export function mat4RotateYTranslate(
  ptr: usize,
  angle: f32,
  tx: f32,
  ty: f32,
  tz: f32,
  scale: f32
): void {
  const c = Mathf.cos(angle) * scale;
  const s = Mathf.sin(angle) * scale;
  memory.fill(ptr, 0, 64);
  store<f32>(ptr + 0, c);
  store<f32>(ptr + 8, -s);
  store<f32>(ptr + 20, scale);
  store<f32>(ptr + 32, s);
  store<f32>(ptr + 40, c);
  store<f32>(ptr + 48, tx);
  store<f32>(ptr + 52, ty);
  store<f32>(ptr + 56, tz);
  store<f32>(ptr + 60, 1.0);
}
