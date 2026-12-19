// Procedural 3D mesh generator (torus, twisted octa-prism, ground terrain) and vertex shader transform.

import {
  clampF32,
  mat4LookAt,
  mat4Mul,
  mat4Perspective,
  mat4RotateYTranslate,
  SCRATCH_MAT_A,
  SCRATCH_MAT_B,
  SCRATCH_MAT_MVP,
} from "./math3d";
import { FB_HEIGHT, FB_WIDTH, setupTriangle } from "./raster_simd";

// Mesh triangle vertex buffer (max 1024 triangles * 9 floats per vertex-pos + 9 floats per vertex-rgb)
export const MAX_MODEL_TRIS: i32 = 1024;
// Each raw model triangle: p0(3), p1(3), p2(3), n0(3), n1(3), n2(3), c0(3), c1(3), c2(3) = 27 floats = 108 bytes
const MODEL_TRI_STRIDE: usize = 108;
const MODEL_TRIS_PTR: usize = memory.data(1024 * 108);

const SCRATCH_PROJ: usize = memory.data(64);
const SCRATCH_VIEW: usize = memory.data(64);
const SCRATCH_VP: usize = memory.data(64);
const SCRATCH_MODEL: usize = memory.data(64);

let gModelTriCount: i32 = 0;

@inline
function pushModelTri(
  x0: f32, y0: f32, z0: f32,
  x1: f32, y1: f32, z1: f32,
  x2: f32, y2: f32, z2: f32,
  nx0: f32, ny0: f32, nz0: f32,
  nx1: f32, ny1: f32, nz1: f32,
  nx2: f32, ny2: f32, nz2: f32,
  r0: f32, g0: f32, b0: f32,
  r1: f32, g1: f32, b1: f32,
  r2: f32, g2: f32, b2: f32
): void {
  if (gModelTriCount >= MAX_MODEL_TRIS) return;
  const p = MODEL_TRIS_PTR + <usize>gModelTriCount * MODEL_TRI_STRIDE;
  store<f32>(p + 0, x0);   store<f32>(p + 4, y0);   store<f32>(p + 8, z0);
  store<f32>(p + 12, x1);  store<f32>(p + 16, y1);  store<f32>(p + 20, z1);
  store<f32>(p + 24, x2);  store<f32>(p + 28, y2);  store<f32>(p + 32, z2);
  store<f32>(p + 36, nx0); store<f32>(p + 40, ny0); store<f32>(p + 44, nz0);
  store<f32>(p + 48, nx1); store<f32>(p + 52, ny1); store<f32>(p + 56, nz1);
  store<f32>(p + 60, nx2); store<f32>(p + 64, ny2); store<f32>(p + 68, nz2);
  store<f32>(p + 72, r0);  store<f32>(p + 76, g0);  store<f32>(p + 80, b0);
  store<f32>(p + 84, r1);  store<f32>(p + 88, g1);  store<f32>(p + 92, b1);
  store<f32>(p + 96, r2);  store<f32>(p + 100, g2); store<f32>(p + 104, b2);
  gModelTriCount++;
}

export function buildTorusMesh(majorSegs: i32, minorSegs: i32, R: f32, r: f32): void {
  gModelTriCount = 0;
  const twoPi: f32 = 6.28318530718;
  for (let i: i32 = 0; i < majorSegs; i++) {
    const u0 = (<f32>i / <f32>majorSegs) * twoPi;
    const u1 = (<f32>(i + 1) / <f32>majorSegs) * twoPi;
    const cu0 = Mathf.cos(u0), su0 = Mathf.sin(u0);
    const cu1 = Mathf.cos(u1), su1 = Mathf.sin(u1);

    for (let j: i32 = 0; j < minorSegs; j++) {
      const v0 = (<f32>j / <f32>minorSegs) * twoPi;
      const v1 = (<f32>(j + 1) / <f32>minorSegs) * twoPi;
      const cv0 = Mathf.cos(v0), sv0 = Mathf.sin(v0);
      const cv1 = Mathf.cos(v1), sv1 = Mathf.sin(v1);

      // Four corners of quad
      const p00x = (R + r * cv0) * cu0, p00y = r * sv0, p00z = (R + r * cv0) * su0;
      const n00x = cv0 * cu0, n00y = sv0, n00z = cv0 * su0;

      const p10x = (R + r * cv0) * cu1, p10y = r * sv0, p10z = (R + r * cv0) * su1;
      const n10x = cv0 * cu1, n10y = sv0, n10z = cv0 * su1;

      const p11x = (R + r * cv1) * cu1, p11y = r * sv1, p11z = (R + r * cv1) * su1;
      const n11x = cv1 * cu1, n11y = sv1, n11z = cv1 * su1;

      const p01x = (R + r * cv1) * cu0, p01y = r * sv1, p01z = (R + r * cv1) * su0;
      const n01x = cv1 * cu0, n01y = sv1, n01z = cv1 * su0;

      const c00r: f32 = 0.45 + 0.45 * cu0;
      const c00g: f32 = 0.45 + 0.45 * sv0;
      const c00b: f32 = 0.55 + 0.35 * su0;

      const c10r: f32 = 0.45 + 0.45 * cu1;
      const c10g: f32 = 0.45 + 0.45 * sv0;
      const c10b: f32 = 0.55 + 0.35 * su1;

      const c11r: f32 = 0.45 + 0.45 * cu1;
      const c11g: f32 = 0.45 + 0.45 * sv1;
      const c11b: f32 = 0.55 + 0.35 * su1;

      const c01r: f32 = 0.45 + 0.45 * cu0;
      const c01g: f32 = 0.45 + 0.45 * sv1;
      const c01b: f32 = 0.55 + 0.35 * su0;

      pushModelTri(
        p00x, p00y, p00z, p10x, p10y, p10z, p11x, p11y, p11z,
        n00x, n00y, n00z, n10x, n10y, n10z, n11x, n11y, n11z,
        c00r, c00g, c00b, c10r, c10g, c10b, c11r, c11g, c11b
      );
      pushModelTri(
        p00x, p00y, p00z, p11x, p11y, p11z, p01x, p01y, p01z,
        n00x, n00y, n00z, n11x, n11y, n11z, n01x, n01y, n01z,
        c00r, c00g, c00b, c11r, c11g, c11b, c01r, c01g, c01b
      );
    }
  }
}

export function addGroundPlane(gridN: i32, halfExtent: f32, yLevel: f32): void {
  const step: f32 = (2.0 * halfExtent) / <f32>gridN;
  for (let iz: i32 = 0; iz < gridN; iz++) {
    const z0 = -halfExtent + <f32>iz * step;
    const z1 = z0 + step;
    for (let ix: i32 = 0; ix < gridN; ix++) {
      const x0 = -halfExtent + <f32>ix * step;
      const x1 = x0 + step;
      const checker: f32 = ((ix + iz) & 1) == 0 ? 0.72 : 0.32;
      const r: f32 = checker * 0.85;
      const g: f32 = checker * 0.90;
      const b: f32 = checker * 1.00;
      const h00: f32 = yLevel + 0.12 * Mathf.sin(x0 * 0.8) * Mathf.cos(z0 * 0.8);
      const h10: f32 = yLevel + 0.12 * Mathf.sin(x1 * 0.8) * Mathf.cos(z0 * 0.8);
      const h11: f32 = yLevel + 0.12 * Mathf.sin(x1 * 0.8) * Mathf.cos(z1 * 0.8);
      const h01: f32 = yLevel + 0.12 * Mathf.sin(x0 * 0.8) * Mathf.cos(z1 * 0.8);

      pushModelTri(
        x0, h00, z0, x0, h01, z1, x1, h11, z1,
        0.0, 1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 0.0,
        r, g, b, r, g, b, r, g, b
      );
      pushModelTri(
        x0, h00, z0, x1, h11, z1, x1, h10, z0,
        0.0, 1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 0.0,
        r, g, b, r, g, b, r, g, b
      );
    }
  }
}

@inline
function transformVertex(
  mvpPtr: usize,
  modelPtr: usize,
  x: f32, y: f32, z: f32,
  nx: f32, ny: f32, nz: f32,
  baseR: f32, baseG: f32, baseB: f32,
  outPtr: usize
): bool {
  const m0 = load<f32>(mvpPtr + 0),  m4 = load<f32>(mvpPtr + 16), m8 = load<f32>(mvpPtr + 32),  m12 = load<f32>(mvpPtr + 48);
  const m1 = load<f32>(mvpPtr + 4),  m5 = load<f32>(mvpPtr + 20), m9 = load<f32>(mvpPtr + 36),  m13 = load<f32>(mvpPtr + 52);
  const m2 = load<f32>(mvpPtr + 8),  m6 = load<f32>(mvpPtr + 24), m10 = load<f32>(mvpPtr + 40), m14 = load<f32>(mvpPtr + 56);
  const m3 = load<f32>(mvpPtr + 12), m7 = load<f32>(mvpPtr + 28), m11 = load<f32>(mvpPtr + 44), m15 = load<f32>(mvpPtr + 60);

  const cx = m0 * x + m4 * y + m8 * z + m12;
  const cy = m1 * x + m5 * y + m9 * z + m13;
  const cz = m2 * x + m6 * y + m10 * z + m14;
  const cw = m3 * x + m7 * y + m11 * z + m15;

  if (cw <= 0.15) return false;
  const invW: f32 = 1.0 / cw;
  const ndcX = cx * invW;
  const ndcY = cy * invW;
  const ndcZ = cz * invW;
  if (ndcZ < -1.0 || ndcZ > 1.0) return false;

  const sx: f32 = (ndcX * 0.5 + 0.5) * <f32>FB_WIDTH;
  const sy: f32 = (<f32>0.5 - ndcY * <f32>0.5) * <f32>FB_HEIGHT;

  // World-space normal lighting (directional sun + rim light)
  const w0 = load<f32>(modelPtr + 0), w4 = load<f32>(modelPtr + 16), w8 = load<f32>(modelPtr + 32);
  const w1 = load<f32>(modelPtr + 4), w5 = load<f32>(modelPtr + 20), w9 = load<f32>(modelPtr + 36);
  const w2 = load<f32>(modelPtr + 8), w6 = load<f32>(modelPtr + 24), w10 = load<f32>(modelPtr + 40);
  let wnx = w0 * nx + w4 * ny + w8 * nz;
  let wny = w1 * nx + w5 * ny + w9 * nz;
  let wnz = w2 * nx + w6 * ny + w10 * nz;
  const nl = Mathf.sqrt(wnx * wnx + wny * wny + wnz * wnz);
  if (nl > 1e-6) {
    const invN: f32 = 1.0 / nl;
    wnx *= invN; wny *= invN; wnz *= invN;
  }

  // Sun direction normalized: (0.485, 0.728, 0.485)
  const ndotl = Mathf.max(0.0, wnx * 0.48507 + wny * 0.72761 + wnz * 0.48507);
  const rim = Mathf.max(0.0, -wnx * 0.577 + wny * 0.577 - wnz * 0.577) * 0.25;
  const lum = clampF32(0.18 + 0.82 * ndotl + rim, 0.0, 1.25);

  store<f32>(outPtr + 0, sx);
  store<f32>(outPtr + 4, sy);
  store<f32>(outPtr + 8, invW);
  store<f32>(outPtr + 12, clampF32(baseR * lum * 255.0, 0.0, 255.0));
  store<f32>(outPtr + 16, clampF32(baseG * lum * 255.0, 0.0, 255.0));
  store<f32>(outPtr + 20, clampF32(baseB * lum * 255.0, 0.0, 255.0));
  return true;
}

const V_SCRATCH_0: usize = memory.data(24);
const V_SCRATCH_1: usize = memory.data(24);
const V_SCRATCH_2: usize = memory.data(24);

export function submitSceneInstance(
  camX: f32, camY: f32, camZ: f32,
  modelAngle: f32,
  tx: f32, ty: f32, tz: f32,
  scale: f32,
  startTri: i32,
  endTri: i32
): i32 {
  mat4Perspective(SCRATCH_PROJ, 0.95, 1.0, 0.3, 40.0);
  mat4LookAt(SCRATCH_VIEW, camX, camY, camZ, 0.0, 0.1, 0.0, 0.0, 1.0, 0.0);
  mat4Mul(SCRATCH_VP, SCRATCH_PROJ, SCRATCH_VIEW);

  mat4RotateYTranslate(SCRATCH_MODEL, modelAngle, tx, ty, tz, scale);
  mat4Mul(SCRATCH_MAT_MVP, SCRATCH_VP, SCRATCH_MODEL);

  let submitted: i32 = 0;
  for (let i: i32 = startTri; i < endTri; i++) {
    const p = MODEL_TRIS_PTR + <usize>i * MODEL_TRI_STRIDE;
    if (!transformVertex(
      SCRATCH_MAT_MVP, SCRATCH_MODEL,
      load<f32>(p + 0), load<f32>(p + 4), load<f32>(p + 8),
      load<f32>(p + 36), load<f32>(p + 40), load<f32>(p + 44),
      load<f32>(p + 72), load<f32>(p + 76), load<f32>(p + 80),
      V_SCRATCH_0
    )) continue;

    if (!transformVertex(
      SCRATCH_MAT_MVP, SCRATCH_MODEL,
      load<f32>(p + 12), load<f32>(p + 16), load<f32>(p + 20),
      load<f32>(p + 48), load<f32>(p + 52), load<f32>(p + 56),
      load<f32>(p + 84), load<f32>(p + 88), load<f32>(p + 92),
      V_SCRATCH_1
    )) continue;

    if (!transformVertex(
      SCRATCH_MAT_MVP, SCRATCH_MODEL,
      load<f32>(p + 24), load<f32>(p + 28), load<f32>(p + 32),
      load<f32>(p + 60), load<f32>(p + 64), load<f32>(p + 68),
      load<f32>(p + 96), load<f32>(p + 100), load<f32>(p + 104),
      V_SCRATCH_2
    )) continue;

    if (setupTriangle(
      load<f32>(V_SCRATCH_0 + 0), load<f32>(V_SCRATCH_0 + 4), load<f32>(V_SCRATCH_0 + 8),
      load<f32>(V_SCRATCH_0 + 12), load<f32>(V_SCRATCH_0 + 16), load<f32>(V_SCRATCH_0 + 20),
      load<f32>(V_SCRATCH_1 + 0), load<f32>(V_SCRATCH_1 + 4), load<f32>(V_SCRATCH_1 + 8),
      load<f32>(V_SCRATCH_1 + 12), load<f32>(V_SCRATCH_1 + 16), load<f32>(V_SCRATCH_1 + 20),
      load<f32>(V_SCRATCH_2 + 0), load<f32>(V_SCRATCH_2 + 4), load<f32>(V_SCRATCH_2 + 8),
      load<f32>(V_SCRATCH_2 + 12), load<f32>(V_SCRATCH_2 + 16), load<f32>(V_SCRATCH_2 + 20)
    )) {
      submitted++;
    }
  }
  return submitted;
}

export function getModelTriCount(): i32 {
  return gModelTriCount;
}
