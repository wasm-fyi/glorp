const PERM_PTR: usize = memory.data(512);
const GRAD_X_PTR: usize = memory.data(16 * 4);
const GRAD_Y_PTR: usize = memory.data(16 * 4);

const BASE_PERM: StaticArray<u8> = [
  151, 160, 137, 91, 90, 15, 131, 13, 201, 95, 96, 53, 194, 233, 7, 225,
  140, 36, 103, 30, 69, 142, 8, 99, 37, 240, 21, 10, 23, 190, 6, 148,
  247, 120, 234, 75, 0, 26, 197, 62, 94, 252, 219, 203, 117, 35, 11, 32,
  57, 177, 33, 88, 237, 149, 56, 87, 174, 20, 125, 136, 171, 168, 68, 175,
  74, 165, 71, 134, 139, 48, 27, 166, 77, 146, 158, 231, 83, 111, 229, 122,
  60, 211, 133, 230, 220, 105, 92, 41, 55, 46, 245, 40, 244, 102, 143, 54,
  65, 25, 63, 161, 1, 216, 80, 73, 209, 76, 132, 187, 208, 89, 18, 169,
  200, 196, 135, 130, 116, 188, 159, 86, 164, 100, 109, 198, 173, 186, 3, 64,
  52, 217, 226, 250, 124, 123, 5, 202, 38, 147, 118, 126, 255, 82, 85, 212,
  207, 206, 59, 227, 47, 16, 58, 17, 182, 189, 28, 42, 223, 183, 170, 213,
  119, 248, 152, 2, 44, 154, 163, 70, 221, 153, 101, 155, 167, 43, 172, 9,
  129, 22, 39, 253, 19, 98, 108, 110, 79, 113, 224, 232, 178, 185, 112, 104,
  218, 246, 97, 228, 251, 34, 242, 193, 238, 210, 144, 12, 191, 179, 162, 241,
  81, 51, 145, 235, 249, 14, 239, 107, 49, 192, 214, 31, 181, 199, 106, 157,
  184, 84, 204, 176, 115, 121, 50, 45, 127, 4, 150, 254, 138, 236, 205, 93,
  222, 114, 67, 29, 24, 72, 243, 141, 128, 195, 78, 66, 215, 61, 156, 180
];

export function initNoiseTables(): void {
  for (let i: i32 = 0; i < 256; i++) {
    const p = unchecked(BASE_PERM[i]);
    store<u8>(PERM_PTR + <usize>i, p);
    store<u8>(PERM_PTR + <usize>(i + 256), p);
  }
  const STEP: f32 = <f32>0.39269908169872414; // 2*pi / 16
  for (let i: i32 = 0; i < 16; i++) {
    const a: f32 = <f32>i * STEP;
    store<f32>(GRAD_X_PTR + (<usize>i << 2), Mathf.cos(a));
    store<f32>(GRAD_Y_PTR + (<usize>i << 2), Mathf.sin(a));
  }
}

@inline
function gradDot4(ix: v128, iy: v128, dx: v128, dy: v128): v128 {
  const m = i32x4.splat(255);
  const ux = v128.and(ix, m);
  const uy = v128.and(iy, m);

  const p0 = <i32>load<u8>(PERM_PTR + <usize>i32x4.extract_lane(ux, 0));
  const p1 = <i32>load<u8>(PERM_PTR + <usize>i32x4.extract_lane(ux, 1));
  const p2 = <i32>load<u8>(PERM_PTR + <usize>i32x4.extract_lane(ux, 2));
  const p3 = <i32>load<u8>(PERM_PTR + <usize>i32x4.extract_lane(ux, 3));

  const g0 = <i32>load<u8>(PERM_PTR + <usize>(p0 + i32x4.extract_lane(uy, 0))) & 15;
  const g1 = <i32>load<u8>(PERM_PTR + <usize>(p1 + i32x4.extract_lane(uy, 1))) & 15;
  const g2 = <i32>load<u8>(PERM_PTR + <usize>(p2 + i32x4.extract_lane(uy, 2))) & 15;
  const g3 = <i32>load<u8>(PERM_PTR + <usize>(p3 + i32x4.extract_lane(uy, 3))) & 15;

  let gx = f32x4.splat(load<f32>(GRAD_X_PTR + (<usize>g0 << 2)));
  gx = f32x4.replace_lane(gx, 1, load<f32>(GRAD_X_PTR + (<usize>g1 << 2)));
  gx = f32x4.replace_lane(gx, 2, load<f32>(GRAD_X_PTR + (<usize>g2 << 2)));
  gx = f32x4.replace_lane(gx, 3, load<f32>(GRAD_X_PTR + (<usize>g3 << 2)));

  let gy = f32x4.splat(load<f32>(GRAD_Y_PTR + (<usize>g0 << 2)));
  gy = f32x4.replace_lane(gy, 1, load<f32>(GRAD_Y_PTR + (<usize>g1 << 2)));
  gy = f32x4.replace_lane(gy, 2, load<f32>(GRAD_Y_PTR + (<usize>g2 << 2)));
  gy = f32x4.replace_lane(gy, 3, load<f32>(GRAD_Y_PTR + (<usize>g3 << 2)));

  return f32x4.add(f32x4.mul(gx, dx), f32x4.mul(gy, dy));
}

@inline
function evalSimplexCorner(t: v128, dot: v128): v128 {
  const zero = f32x4.splat(0.0);
  const tc = f32x4.max(t, zero);
  const t2 = f32x4.mul(tc, tc);
  const t4 = f32x4.mul(t2, t2);
  return f32x4.mul(t4, dot);
}

export function simplex2d_x4(vx: v128, vy: v128): v128 {
  const F2 = f32x4.splat(0.3660254037844386);
  const G2 = f32x4.splat(0.21132486540518713);
  const TWO_G2 = f32x4.splat(0.42264973081037427);
  const ONE = f32x4.splat(1.0);
  const ZERO = f32x4.splat(0.0);
  const HALF = f32x4.splat(0.5);

  const s = f32x4.mul(f32x4.add(vx, vy), F2);
  const i_f = f32x4.floor(f32x4.add(vx, s));
  const j_f = f32x4.floor(f32x4.add(vy, s));

  const t = f32x4.mul(f32x4.add(i_f, j_f), G2);
  const x0 = f32x4.sub(vx, f32x4.sub(i_f, t));
  const y0 = f32x4.sub(vy, f32x4.sub(j_f, t));

  const mask = f32x4.gt(x0, y0);
  const i1_f = v128.bitselect(ONE, ZERO, mask);
  const j1_f = v128.bitselect(ZERO, ONE, mask);

  const x1 = f32x4.add(f32x4.sub(x0, i1_f), G2);
  const y1 = f32x4.add(f32x4.sub(y0, j1_f), G2);
  const x2 = f32x4.add(f32x4.sub(x0, ONE), TWO_G2);
  const y2 = f32x4.add(f32x4.sub(y0, ONE), TWO_G2);

  const ii = i32x4.trunc_sat_f32x4_s(i_f);
  const jj = i32x4.trunc_sat_f32x4_s(j_f);
  const i1 = i32x4.trunc_sat_f32x4_s(i1_f);
  const j1 = i32x4.trunc_sat_f32x4_s(j1_f);
  const IONE = i32x4.splat(1);

  const t0 = f32x4.sub(HALF, f32x4.add(f32x4.mul(x0, x0), f32x4.mul(y0, y0)));
  const t1 = f32x4.sub(HALF, f32x4.add(f32x4.mul(x1, x1), f32x4.mul(y1, y1)));
  const t2 = f32x4.sub(HALF, f32x4.add(f32x4.mul(x2, x2), f32x4.mul(y2, y2)));

  const d0 = gradDot4(ii, jj, x0, y0);
  const d1 = gradDot4(i32x4.add(ii, i1), i32x4.add(jj, j1), x1, y1);
  const d2 = gradDot4(i32x4.add(ii, IONE), i32x4.add(jj, IONE), x2, y2);

  const n0 = evalSimplexCorner(t0, d0);
  const n1 = evalSimplexCorner(t1, d1);
  const n2 = evalSimplexCorner(t2, d2);

  return f32x4.mul(f32x4.splat(70.0), f32x4.add(f32x4.add(n0, n1), n2));
}

@inline
function fade4(t: v128): v128 {
  const c6 = f32x4.splat(6.0);
  const c15 = f32x4.splat(15.0);
  const c10 = f32x4.splat(10.0);
  const inner = f32x4.add(f32x4.mul(t, f32x4.sub(f32x4.mul(t, c6), c15)), c10);
  return f32x4.mul(f32x4.mul(t, t), f32x4.mul(t, inner));
}

@inline
function lerp4(a: v128, b: v128, t: v128): v128 {
  return f32x4.add(a, f32x4.mul(t, f32x4.sub(b, a)));
}

export function perlin2d_x4(vx: v128, vy: v128): v128 {
  const ONE = f32x4.splat(1.0);
  const IONE = i32x4.splat(1);

  const ix_f = f32x4.floor(vx);
  const iy_f = f32x4.floor(vy);
  const fx = f32x4.sub(vx, ix_f);
  const fy = f32x4.sub(vy, iy_f);

  const u = fade4(fx);
  const v = fade4(fy);

  const ix = i32x4.trunc_sat_f32x4_s(ix_f);
  const iy = i32x4.trunc_sat_f32x4_s(iy_f);
  const ix1 = i32x4.add(ix, IONE);
  const iy1 = i32x4.add(iy, IONE);

  const fx1 = f32x4.sub(fx, ONE);
  const fy1 = f32x4.sub(fy, ONE);

  const n00 = gradDot4(ix, iy, fx, fy);
  const n10 = gradDot4(ix1, iy, fx1, fy);
  const n01 = gradDot4(ix, iy1, fx, fy1);
  const n11 = gradDot4(ix1, iy1, fx1, fy1);

  const nx0 = lerp4(n00, n10, u);
  const nx1 = lerp4(n01, n11, u);
  return lerp4(nx0, nx1, v);
}

export function fbmSimplex4x(vx: v128, vy: v128): v128 {
  let sum = f32x4.splat(0.0);
  let amp = f32x4.splat(0.5);
  let px = vx;
  let py = vy;
  const lac = f32x4.splat(2.03);
  const gain = f32x4.splat(0.5);
  for (let oct: i32 = 0; oct < 4; oct++) {
    sum = f32x4.add(sum, f32x4.mul(amp, simplex2d_x4(px, py)));
    px = f32x4.mul(px, lac);
    py = f32x4.mul(py, lac);
    amp = f32x4.mul(amp, gain);
  }
  return sum;
}

export function fbmPerlin4x(vx: v128, vy: v128): v128 {
  let sum = f32x4.splat(0.0);
  let amp = f32x4.splat(0.5);
  let px = vx;
  let py = vy;
  const lac = f32x4.splat(2.01);
  const gain = f32x4.splat(0.5);
  for (let oct: i32 = 0; oct < 4; oct++) {
    sum = f32x4.add(sum, f32x4.mul(amp, perlin2d_x4(px, py)));
    px = f32x4.mul(px, lac);
    py = f32x4.mul(py, lac);
    amp = f32x4.mul(amp, gain);
  }
  return sum;
}
