import {
  MAT_GRASS,
  MAT_STONE,
  MAT_DIRT,
  MAT_WOOD,
  MAT_LEAVES,
  MAT_WATER,
  MAT_GLOW,
} from "./voxel";
import {
  traceVoxelDDA,
  hitX,
  hitY,
  hitZ,
  hitMat,
  hitAxis,
  hitSign,
  hitT,
  hitU,
  hitV,
} from "./dda";
import { computeVoxelFaceAO } from "./ao";

export const IMG_W: i32 = 128;
export const IMG_H: i32 = 96;
export const IMG_BYTES: i32 = IMG_W * IMG_H * 3;
export const FB_PTR: usize = memory.data(36864); // 128 * 96 * 3

export let lastHits: u32 = 0;
export let lastAoSum: u64 = 0;

@inline
function clamp01(x: f32): f32 {
  if (x < 0.0) return 0.0;
  if (x > 1.0) return 1.0;
  return x;
}

@inline
function materialR(mat: u8, axis: i32, sign: i32): f32 {
  if (mat == MAT_GRASS) return (axis == 1 && sign > 0) ? 0.30 : 0.45;
  if (mat == MAT_STONE) return 0.56;
  if (mat == MAT_DIRT) return 0.48;
  if (mat == MAT_WOOD) return 0.44;
  if (mat == MAT_LEAVES) return 0.22;
  if (mat == MAT_WATER) return 0.16;
  if (mat == MAT_GLOW) return 1.00;
  return 0.8;
}

@inline
function materialG(mat: u8, axis: i32, sign: i32): f32 {
  if (mat == MAT_GRASS) return (axis == 1 && sign > 0) ? 0.64 : 0.38;
  if (mat == MAT_STONE) return 0.58;
  if (mat == MAT_DIRT) return 0.34;
  if (mat == MAT_WOOD) return 0.28;
  if (mat == MAT_LEAVES) return 0.52;
  if (mat == MAT_WATER) return 0.46;
  if (mat == MAT_GLOW) return 0.84;
  return 0.8;
}

@inline
function materialB(mat: u8, axis: i32, sign: i32): f32 {
  if (mat == MAT_GRASS) return (axis == 1 && sign > 0) ? 0.26 : 0.24;
  if (mat == MAT_STONE) return 0.61;
  if (mat == MAT_DIRT) return 0.22;
  if (mat == MAT_WOOD) return 0.16;
  if (mat == MAT_LEAVES) return 0.24;
  if (mat == MAT_WATER) return 0.72;
  if (mat == MAT_GLOW) return 0.42;
  return 0.8;
}

export function renderVoxelScene(
  camX: f32,
  camY: f32,
  camZ: f32,
  lookX: f32,
  lookY: f32,
  lookZ: f32
): void {
  // Camera orthonormal basis
  let fx = lookX - camX;
  let fy = lookY - camY;
  let fz = lookZ - camZ;
  const flen = Mathf.sqrt(fx * fx + fy * fy + fz * fz);
  fx /= flen; fy /= flen; fz /= flen;

  // right = normalize(cross(forward, (0, 1, 0)))
  let rx = -fz;
  let ry: f32 = 0.0;
  let rz = fx;
  const rlen = Mathf.sqrt(rx * rx + rz * rz);
  rx /= rlen; rz /= rlen;

  // up = cross(right, forward)
  const ux = ry * fz - rz * fy;
  const uy = rz * fx - rx * fz;
  const uz = rx * fy - ry * fx;

  // Sun direction normalized
  let sx: f32 = 0.56;
  let sy: f32 = 0.72;
  let sz: f32 = -0.41;
  const slen = Mathf.sqrt(sx * sx + sy * sy + sz * sz);
  sx /= slen; sy /= slen; sz /= slen;

  const aspect = <f32>IMG_W / <f32>IMG_H;
  const fovScale: f32 = 0.62;

  lastHits = 0;
  lastAoSum = 0;

  for (let py: i32 = 0; py < IMG_H; py++) {
    const ndcY: f32 = (<f32>1.0 - <f32>2.0 * (<f32>py + <f32>0.5) / <f32>IMG_H) * fovScale;
    for (let px: i32 = 0; px < IMG_W; px++) {
      const ndcX: f32 = (<f32>2.0 * (<f32>px + <f32>0.5) / <f32>IMG_W - <f32>1.0) * aspect * fovScale;

      let dx: f32 = fx + rx * ndcX + ux * ndcY;
      let dy: f32 = fy + ry * ndcX + uy * ndcY;
      let dz: f32 = fz + rz * ndcX + uz * ndcY;
      const dlen: f32 = Mathf.sqrt(dx * dx + dy * dy + dz * dz);
      dx /= dlen; dy /= dlen; dz /= dlen;

      let r: f32 = 0.0;
      let g: f32 = 0.0;
      let b: f32 = 0.0;

      if (traceVoxelDDA(camX, camY, camZ, dx, dy, dz, 192, true)) {
        lastHits++;

        const hx = hitX;
        const hy = hitY;
        const hz = hitZ;
        const mat = hitMat;
        const axis = hitAxis;
        const sign = hitSign;
        const t = hitT;
        const u = hitU;
        const v = hitV;

        const ao: f32 = computeVoxelFaceAO(hx, hy, hz, axis, sign, u, v);
        lastAoSum += <u64>(ao * <f32>1024.0);

        let nx: f32 = 0.0;
        let ny: f32 = 0.0;
        let nz: f32 = 0.0;
        if (axis == 0) nx = <f32>sign;
        else if (axis == 1) ny = <f32>sign;
        else nz = <f32>sign;

        let ndotl: f32 = nx * sx + ny * sy + nz * sz;
        if (ndotl < 0.0) ndotl = 0.0;

        // Shadow ray via Amanatides-Woo DDA
        let shadow: f32 = 1.0;
        if (ndotl > 0.01 && mat != MAT_GLOW) {
          const pxHit: f32 = camX + dx * t + nx * <f32>0.02;
          const pyHit: f32 = camY + dy * t + ny * <f32>0.02;
          const pzHit: f32 = camZ + dz * t + nz * <f32>0.02;
          if (traceVoxelDDA(pxHit, pyHit, pzHit, sx, sy, sz, 96, false)) {
            shadow = 0.25;
          }
        }

        // Subtle voxel edge bevel shading
        const edgeDist: f32 = Mathf.min(Mathf.min(u, <f32>1.0 - u), Mathf.min(v, <f32>1.0 - v));
        const edgeShade: f32 = edgeDist < 0.06 ? <f32>0.90 : <f32>1.0;

        const mr: f32 = materialR(mat, axis, sign);
        const mg: f32 = materialG(mat, axis, sign);
        const mb: f32 = materialB(mat, axis, sign);

        if (mat == MAT_GLOW) {
          r = mr; g = mg; b = mb;
        } else {
          const light: f32 = (<f32>0.34 * ao + <f32>0.82 * ndotl * shadow * (<f32>0.5 + <f32>0.5 * ao)) * edgeShade;
          r = mr * light;
          g = mg * light;
          b = mb * light;
        }

        // Distance aerial perspective fog
        const fog: f32 = clamp01((t - <f32>38.0) / <f32>72.0);
        r = r + (<f32>0.66 - r) * fog;
        g = g + (<f32>0.78 - g) * fog;
        b = b + (<f32>0.92 - b) * fog;
      } else {
        // Sky gradient
        const skyT: f32 = clamp01(dy * <f32>0.5 + <f32>0.5);
        r = <f32>0.66 + (<f32>0.24 - <f32>0.66) * skyT;
        g = <f32>0.78 + (<f32>0.48 - <f32>0.78) * skyT;
        b = <f32>0.92 + (<f32>0.86 - <f32>0.92) * skyT;
      }

      const outIdx = (<usize>(py * IMG_W + px)) * 3;
      store<u8>(FB_PTR + outIdx + 0, <u8>(clamp01(r) * 255.0));
      store<u8>(FB_PTR + outIdx + 1, <u8>(clamp01(g) * 255.0));
      store<u8>(FB_PTR + outIdx + 2, <u8>(clamp01(b) * 255.0));
    }
  }
}
