import { bindGlobalMat, jointParent, normMat, NUM_JOINTS, skinMat } from "./skeleton";

export const MAX_VERTS: i32 = 1600;
export const MAX_TRIS: i32 = 2800;
export const FB_W: i32 = 72;
export const FB_H: i32 = 72;

// Rest vertices and normals
export const restPos = new StaticArray<f32>(MAX_VERTS * 3);
export const restNorm = new StaticArray<f32>(MAX_VERTS * 3);

// 4-bone indices and weights per vertex
export const boneIdx = new StaticArray<u8>(MAX_VERTS * 4);
export const boneWeight = new StaticArray<f32>(MAX_VERTS * 4);

// Deformed output vertices and normals
export const defPos = new StaticArray<f32>(MAX_VERTS * 3);
export const defNorm = new StaticArray<f32>(MAX_VERTS * 3);

// Triangle index buffer
export const triIdx = new StaticArray<u16>(MAX_TRIS * 3);

// Rasterizer framebuffer
export const depthBuf = new StaticArray<f32>(FB_W * FB_H);
export const colorBuf = new StaticArray<u8>(FB_W * FB_H * 4);

export let numVerts: i32 = 0;
export let numTris: i32 = 0;
export let minBoundX: f32 = 0.0;
export let maxBoundX: f32 = 0.0;
export let minBoundY: f32 = 0.0;
export let maxBoundY: f32 = 0.0;
export let rasterPixels: u32 = 0;

function addVertex(
  px: f32,
  py: f32,
  pz: f32,
  nx: f32,
  ny: f32,
  nz: f32,
  b0: i32,
  b1: i32,
  b2: i32,
  b3: i32,
  w0: f32,
  w1: f32,
  w2: f32,
  w3: f32
): i32 {
  const v = numVerts++;
  const v3 = v * 3;
  const v4 = v * 4;
  unchecked(restPos[v3 + 0] = px);
  unchecked(restPos[v3 + 1] = py);
  unchecked(restPos[v3 + 2] = pz);

  const nl = Mathf.sqrt(nx * nx + ny * ny + nz * nz);
  const invN: f32 = nl > 1e-8 ? 1.0 / nl : 1.0;
  unchecked(restNorm[v3 + 0] = nx * invN);
  unchecked(restNorm[v3 + 1] = ny * invN);
  unchecked(restNorm[v3 + 2] = nz * invN);

  const ws = w0 + w1 + w2 + w3;
  const invW: f32 = ws > 1e-8 ? 1.0 / ws : 1.0;
  unchecked(boneIdx[v4 + 0] = <u8>b0);
  unchecked(boneIdx[v4 + 1] = <u8>b1);
  unchecked(boneIdx[v4 + 2] = <u8>b2);
  unchecked(boneIdx[v4 + 3] = <u8>b3);

  unchecked(boneWeight[v4 + 0] = w0 * invW);
  unchecked(boneWeight[v4 + 1] = w1 * invW);
  unchecked(boneWeight[v4 + 2] = w2 * invW);
  unchecked(boneWeight[v4 + 3] = w3 * invW);
  return v;
}

function addTri(a: i32, b: i32, c: i32): void {
  if (numTris >= MAX_TRIS) return;
  const t = numTris++ * 3;
  unchecked(triIdx[t + 0] = <u16>a);
  unchecked(triIdx[t + 1] = <u16>b);
  unchecked(triIdx[t + 2] = <u16>c);
}

// Build articulated cylindrical mesh segments around each bone with 4-bone blend weights
export function buildArticulatedMesh(): void {
  numVerts = 0;
  numTris = 0;

  const rings: i32 = 5;
  const sides: i32 = 12;

  for (let j: i32 = 1; j < NUM_JOINTS; j++) {
    const p = unchecked(jointParent[j]);
    if (p < 0) continue;

    const px = unchecked(bindGlobalMat[p * 16 + 12]);
    const py = unchecked(bindGlobalMat[p * 16 + 13]);
    const pz = unchecked(bindGlobalMat[p * 16 + 14]);
    const cx = unchecked(bindGlobalMat[j * 16 + 12]);
    const cy = unchecked(bindGlobalMat[j * 16 + 13]);
    const cz = unchecked(bindGlobalMat[j * 16 + 14]);

    let dx = cx - px;
    let dy = cy - py;
    let dz = cz - pz;
    const len = Mathf.sqrt(dx * dx + dy * dy + dz * dz);
    if (len < 1e-4) continue;
    dx /= len;
    dy /= len;
    dz /= len;

    // Orthonormal radial basis around bone axis
    let ux: f32 = Mathf.abs(dy) < 0.9 ? 0.0 : 1.0;
    let uy: f32 = Mathf.abs(dy) < 0.9 ? 1.0 : 0.0;
    let uz: f32 = 0.0;
    // sideA = normalize(cross(dir, up))
    let ax = dy * uz - dz * uy;
    let ay = dz * ux - dx * uz;
    let az = dx * uy - dy * ux;
    const al = Mathf.sqrt(ax * ax + ay * ay + az * az);
    ax /= al;
    ay /= al;
    az /= al;
    // sideB = cross(dir, sideA)
    const bx = dy * az - dz * ay;
    const by = dz * ax - dx * az;
    const bz = dx * ay - dy * ax;

    const gp = unchecked(jointParent[p]) >= 0 ? unchecked(jointParent[p]) : p;
    const rootB = 0;
    const radiusBase: f32 = j <= 5 ? 0.14 : (j == 6 || j == 10 || j == 14 || j == 19 ? 0.08 : 0.058);

    const startV = numVerts;
    for (let r: i32 = 0; r < rings; r++) {
      const t = <f32>r / <f32>(rings - 1);
      const rad = radiusBase * (0.85 + 0.25 * Mathf.sin(t * 3.14159265));
      const mx = px + (cx - px) * t;
      const my = py + (cy - py) * t;
      const mz = pz + (cz - pz) * t;

      // Smooth 4-bone weights blending child (j), parent (p), grandparent (gp), and pelvis (0)
      const wChild: f32 = t * 0.62 + 0.10;
      const wParent: f32 = (<f32>1.0 - t) * <f32>0.60 + <f32>0.12;
      const wGrand: f32 = (<f32>1.0 - t) * <f32>0.14 + <f32>0.02;
      const wRoot: f32 = 0.04;

      for (let s: i32 = 0; s < sides; s++) {
        const ang = (<f32>s / <f32>sides) * 6.2831853;
        const ca = Mathf.cos(ang);
        const sa = Mathf.sin(ang);
        const nx = ax * ca + bx * sa;
        const ny = ay * ca + by * sa;
        const nz = az * ca + bz * sa;
        addVertex(
          mx + nx * rad,
          my + ny * rad,
          mz + nz * rad,
          nx,
          ny,
          nz,
          j,
          p,
          gp,
          rootB,
          wChild,
          wParent,
          wGrand,
          wRoot
        );
      }
    }

    for (let r: i32 = 0; r < rings - 1; r++) {
      for (let s: i32 = 0; s < sides; s++) {
        const sNext = (s + 1) % sides;
        const i0 = startV + r * sides + s;
        const i1 = startV + r * sides + sNext;
        const i2 = startV + (r + 1) * sides + sNext;
        const i3 = startV + (r + 1) * sides + s;
        addTri(i0, i1, i2);
        addTri(i0, i2, i3);
      }
    }
  }
}

// 4-bone Linear Blend Skinning (LBS) + 3x3 normal matrix blend
export function deformMeshLBS(): void {
  minBoundX = 1e9;
  maxBoundX = -1e9;
  minBoundY = 1e9;
  maxBoundY = -1e9;

  for (let v: i32 = 0; v < numVerts; v++) {
    const v3 = v * 3;
    const v4 = v * 4;
    const px = unchecked(restPos[v3 + 0]);
    const py = unchecked(restPos[v3 + 1]);
    const pz = unchecked(restPos[v3 + 2]);
    const nx = unchecked(restNorm[v3 + 0]);
    const ny = unchecked(restNorm[v3 + 1]);
    const nz = unchecked(restNorm[v3 + 2]);

    let ox: f32 = 0.0;
    let oy: f32 = 0.0;
    let oz: f32 = 0.0;
    let onx: f32 = 0.0;
    let ony: f32 = 0.0;
    let onz: f32 = 0.0;

    for (let k: i32 = 0; k < 4; k++) {
      const w = unchecked(boneWeight[v4 + k]);
      const b = <i32>unchecked(boneIdx[v4 + k]);
      const mOff = b * 16;
      const nOff = b * 9;

      const tx =
        unchecked(skinMat[mOff + 0]) * px +
        unchecked(skinMat[mOff + 4]) * py +
        unchecked(skinMat[mOff + 8]) * pz +
        unchecked(skinMat[mOff + 12]);
      const ty =
        unchecked(skinMat[mOff + 1]) * px +
        unchecked(skinMat[mOff + 5]) * py +
        unchecked(skinMat[mOff + 9]) * pz +
        unchecked(skinMat[mOff + 13]);
      const tz =
        unchecked(skinMat[mOff + 2]) * px +
        unchecked(skinMat[mOff + 6]) * py +
        unchecked(skinMat[mOff + 10]) * pz +
        unchecked(skinMat[mOff + 14]);

      ox += w * tx;
      oy += w * ty;
      oz += w * tz;

      const rnx =
        unchecked(normMat[nOff + 0]) * nx +
        unchecked(normMat[nOff + 3]) * ny +
        unchecked(normMat[nOff + 6]) * nz;
      const rny =
        unchecked(normMat[nOff + 1]) * nx +
        unchecked(normMat[nOff + 4]) * ny +
        unchecked(normMat[nOff + 7]) * nz;
      const rnz =
        unchecked(normMat[nOff + 2]) * nx +
        unchecked(normMat[nOff + 5]) * ny +
        unchecked(normMat[nOff + 8]) * nz;

      onx += w * rnx;
      ony += w * rny;
      onz += w * rnz;
    }

    const nl = Mathf.sqrt(onx * onx + ony * ony + onz * onz);
    const invN: f32 = nl > 1e-8 ? 1.0 / nl : 1.0;

    unchecked(defPos[v3 + 0] = ox);
    unchecked(defPos[v3 + 1] = oy);
    unchecked(defPos[v3 + 2] = oz);
    unchecked(defNorm[v3 + 0] = onx * invN);
    unchecked(defNorm[v3 + 1] = ony * invN);
    unchecked(defNorm[v3 + 2] = onz * invN);

    if (ox < minBoundX) minBoundX = ox;
    if (ox > maxBoundX) maxBoundX = ox;
    if (oy < minBoundY) minBoundY = oy;
    if (oy > maxBoundY) maxBoundY = oy;
  }
}

@inline
function edgeFn(ax: f32, ay: f32, bx: f32, by: f32, cx: f32, cy: f32): f32 {
  return (cx - ax) * (by - ay) - (cy - ay) * (bx - ax);
}

export function rasterizeDeformedMesh(camYaw: f32): void {
  const npix = FB_W * FB_H;
  for (let i: i32 = 0; i < npix; i++) {
    unchecked(depthBuf[i] = 1e9);
    const p = i * 4;
    unchecked(colorBuf[p + 0] = 22);
    unchecked(colorBuf[p + 1] = 26);
    unchecked(colorBuf[p + 2] = 36);
    unchecked(colorBuf[p + 3] = 255);
  }
  rasterPixels = 0;

  const cy = Mathf.cos(camYaw);
  const sy = Mathf.sin(camYaw);
  const camZ: f32 = -2.45;
  const focal: f32 = 76.0;
  const halfW: f32 = <f32>FB_W * 0.5;
  const halfH: f32 = <f32>FB_H * 0.5;

  const lx: f32 = 0.54;
  const ly: f32 = 0.72;
  const lz: f32 = -0.43;

  for (let t: i32 = 0; t < numTris; t++) {
    const ti = t * 3;
    const i0 = <i32>unchecked(triIdx[ti + 0]);
    const i1 = <i32>unchecked(triIdx[ti + 1]);
    const i2 = <i32>unchecked(triIdx[ti + 2]);

    const p0x = unchecked(defPos[i0 * 3 + 0]);
    const p0y = unchecked(defPos[i0 * 3 + 1]) - 0.85;
    const p0z = unchecked(defPos[i0 * 3 + 2]);
    const p1x = unchecked(defPos[i1 * 3 + 0]);
    const p1y = unchecked(defPos[i1 * 3 + 1]) - 0.85;
    const p1z = unchecked(defPos[i1 * 3 + 2]);
    const p2x = unchecked(defPos[i2 * 3 + 0]);
    const p2y = unchecked(defPos[i2 * 3 + 1]) - 0.85;
    const p2z = unchecked(defPos[i2 * 3 + 2]);

    const z0 = p0x * sy + p0z * cy - camZ;
    const z1 = p1x * sy + p1z * cy - camZ;
    const z2 = p2x * sy + p2z * cy - camZ;
    if (z0 < 0.2 || z1 < 0.2 || z2 < 0.2) continue;

    const rx0 = p0x * cy - p0z * sy;
    const rx1 = p1x * cy - p1z * sy;
    const rx2 = p2x * cy - p2z * sy;

    const sx0 = halfW + (rx0 / z0) * focal;
    const sy0 = halfH - (p0y / z0) * focal;
    const sx1 = halfW + (rx1 / z1) * focal;
    const sy1 = halfH - (p1y / z1) * focal;
    const sx2 = halfW + (rx2 / z2) * focal;
    const sy2 = halfH - (p2y / z2) * focal;

    const area = edgeFn(sx0, sy0, sx1, sy1, sx2, sy2);
    if (area <= 1e-4) continue;
    const invArea: f32 = 1.0 / area;

    let minX = <i32>Mathf.floor(Mathf.min(sx0, Mathf.min(sx1, sx2)));
    let maxX = <i32>Mathf.ceil(Mathf.max(sx0, Mathf.max(sx1, sx2)));
    let minY = <i32>Mathf.floor(Mathf.min(sy0, Mathf.min(sy1, sy2)));
    let maxY = <i32>Mathf.ceil(Mathf.max(sy0, Mathf.max(sy1, sy2)));

    if (minX < 0) minX = 0;
    if (maxX >= FB_W) maxX = FB_W - 1;
    if (minY < 0) minY = 0;
    if (maxY >= FB_H) maxY = FB_H - 1;

    const n0 = Mathf.max(
      0.0,
      unchecked(defNorm[i0 * 3 + 0]) * lx +
        unchecked(defNorm[i0 * 3 + 1]) * ly +
        unchecked(defNorm[i0 * 3 + 2]) * lz
    );
    const n1 = Mathf.max(
      0.0,
      unchecked(defNorm[i1 * 3 + 0]) * lx +
        unchecked(defNorm[i1 * 3 + 1]) * ly +
        unchecked(defNorm[i1 * 3 + 2]) * lz
    );
    const n2 = Mathf.max(
      0.0,
      unchecked(defNorm[i2 * 3 + 0]) * lx +
        unchecked(defNorm[i2 * 3 + 1]) * ly +
        unchecked(defNorm[i2 * 3 + 2]) * lz
    );

    for (let y: i32 = minY; y <= maxY; y++) {
      const py = <f32>y + 0.5;
      for (let x: i32 = minX; x <= maxX; x++) {
        const px = <f32>x + 0.5;
        const b0 = edgeFn(sx1, sy1, sx2, sy2, px, py) * invArea;
        const b1 = edgeFn(sx2, sy2, sx0, sy0, px, py) * invArea;
        const b2 = edgeFn(sx0, sy0, sx1, sy1, px, py) * invArea;
        if (b0 >= 0.0 && b1 >= 0.0 && b2 >= 0.0) {
          const z: f32 = b0 * z0 + b1 * z1 + b2 * z2;
          const idx = y * FB_W + x;
          if (z < unchecked(depthBuf[idx])) {
            unchecked(depthBuf[idx] = z);
            rasterPixels++;
            const ndotl: f32 = b0 * n0 + b1 * n1 + b2 * n2;
            const shade: f32 = Mathf.min(<f32>1.0, <f32>0.22 + <f32>0.78 * ndotl);
            const p = idx * 4;
            unchecked(colorBuf[p + 0] = <u8>(shade * 230.0));
            unchecked(colorBuf[p + 1] = <u8>(shade * 165.0));
            unchecked(colorBuf[p + 2] = <u8>(shade * 105.0));
          }
        }
      }
    }
  }
}
